import Observation
import SwiftUI

/// The paywall's first page: 66 visits around the logo, and the day the last
/// one lands.
struct OBVisitsPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var count = OBVisitCount()
    @State private var dates: [Date] = []
    @State private var hold: Hold?
    @GestureState private var isTouching = false

    /// What the finger took hold of.
    private enum Hold { case ring, logo, nothing }

    var body: some View {
        OBPageBody {
            ring
            Spacer(minLength: 0)
            OBVisitsHeadline(count: count.value, dates: dates)
                .obItem(0)
            OBParagraph(note, item: 1)
                .padding(.top, m.r(1.3))
                .padding(.bottom, m.r(1.4))
        }
        .onAppear { arrive() }
        .task { await celebrate() }
        .onDisappear { count.value.stop() }
    }

    private var note: String {
        "66 visits is your habit goal. Start \(flow.answers.nextDayInSentence()), keep \(flow.answers.days.count) days a week, and that’s the date."
    }

    private var ring: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: m.r(31))
            .contentShape(.rect)
            .gesture(drag)
            .onChange(of: isTouching) { _, isDown in
                if !isDown { letGo(velocity: 0) }
            }
            .accessibilityElement()
            .accessibilityLabel("66 visits around the GymLock logo")
            .accessibilityValue("Visit \(OBVisitCount.visit(count.value.target))")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : -1
                let next = min(66, max(1, OBVisitCount.visit(count.value.target) + step))
                count.value.spring(to: Double(next), 0.16)
            }
            .obAnchor(.visitRing)
    }

    // MARK: Arriving

    /// The count runs once. Coming back, the ring is already full.
    private var isReplay: Bool { layer.direction < 0 || flow.seen.contains(.visits) }

    private func arrive() {
        dates = flow.answers.visitDates(66)
        count.value.isCalm = calm
        count.bind(flow: flow, layer: layer)
        if isReplay {
            count.value.set(66)
        } else {
            count.value.set(0)
            count.value.spring(to: 66, 2.1, 1, delay: 0.52)
        }
        flow.dial.set(.yaw, -0.95)
        flow.dial.set(.unlock, 0)
        flow.dial.spring([.yaw: 0], 1.5, 0.6, delay: 0.2)
    }

    private func celebrate() async {
        guard !isReplay else { return }
        try? await Task.sleep(for: .seconds(2.5))
        guard !Task.isCancelled, !layer.isLeaving, flow.page == .visits else { return }
        OBFeedback.success()
    }

    // MARK: The finger

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(OBStageSpace.name))
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                guard !layer.isLeaving, let frame = flow.anchors[.visitRing] else { return }
                if hold == nil { take(at: value.startLocation, in: frame) }
                switch hold {
                case .ring: scrub(to: value.location, in: frame)
                case .logo: flow.dial.turnLogo(by: value.translation.width)
                default: break
                }
            }
            .onEnded { value in letGo(velocity: value.velocity.width) }
    }

    /// The middle turns the logo, the band around it scrubs the visits.
    private func take(at point: CGPoint, in frame: CGRect) {
        let distance = hypot(point.x - frame.midX, point.y - frame.midY) / max(1, frame.height / 2)
        if distance < 0.7 {
            hold = .logo
        } else if distance <= 1.25 {
            hold = .ring
            count.grab()
            OBFeedback.grab()
        } else {
            hold = .nothing
        }
    }

    private func scrub(to point: CGPoint, in frame: CGRect) {
        let dx = Double(point.x - frame.midX)
        let dy = Double(point.y - frame.midY)
        var angle = (atan2(dy, dx) * 180 / Double.pi + 90).truncatingRemainder(dividingBy: 360)
        if angle < 0 { angle += 360 }
        var next = angle / 360 * 66
        let current = count.value.value
        // Past the top it stays at the end it came from.
        if next < 12, current > 54 { next = 66 }
        if next > 54, current < 12 { next = 1 }
        count.value.spring(to: max(1, next), 0.16)
    }

    private func letGo(velocity: CGFloat) {
        let was = hold
        hold = nil
        if was == .logo { flow.dial.releaseLogo(velocity: velocity) }
        guard was == .ring else { return }
        count.isHeld = false
        count.value.spring(to: 66, 1.1, 1, delay: 0.9)
    }
}

/// The count on its spring, and what it does on every frame.
@MainActor
private final class OBVisitCount {
    let value = OBDriver(0)
    var isHeld = false
    private var last = -1
    private var notches = OBNotches(step: 1, bigEvery: 6)

    static func visit(_ position: Double) -> Int { min(66, max(1, Int(position.rounded()))) }

    func bind(flow: OBFlow, layer: OBLayer) {
        value.onFrame = { [weak self, weak flow, weak layer] position in
            guard let self, let flow, let layer, !layer.isLeaving else { return }
            flow.dial.set(.visitCount, min(66, max(0, position)))
            self.feel(position)
        }
    }

    func grab() {
        value.stop()
        isHeld = true
        notches.reset()
        notches.move(to: value.value)
    }

    private func feel(_ position: Double) {
        let visit = Self.visit(position)
        if isHeld {
            notches.move(to: position)
        } else if visit != last, visit % 6 == 0, last > 0 {
            OBFeedback.notch()
        }
        last = visit
    }
}

/// Changes with every number, so it is plain text and not words that arrive.
private struct OBVisitsHeadline: View {
    let count: OBDriver
    let dates: [Date]

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    private var visit: Int { min(66, max(1, Int(count.value.rounded()))) }

    private var day: String {
        let date: Date = visit <= dates.count ? dates[visit - 1] : (dates.last ?? Date())
        let style = Date.FormatStyle(locale: Locale(identifier: "en_US"))
        return date.formatted(style.month(.wide).day())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line("Visit \(visit) lands")
            line("on \(day).")
        }
        .foregroundStyle(tone.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String) -> some View {
        let size = m.r(3.25)
        return Text(text)
            .font(.ob(size, 700))
            .tracking(-0.028 * size)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: size * 1.07)
    }
}
