import Foundation
import Observation
import QuartzCore
import SwiftUI
import UIKit

/// Bedtime, wake-up and gym time: the day is a wheel and you spin it.
/// The dial itself is drawn by the stage; this page owns the words, the big
/// time and the finger on the wheel.
struct OBClockPage: View {
    let page: OBPage

    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var model = OBSpinModel()
    @State private var isWheelOpen = false
    /// Goes back to false even when iOS takes the touch away.
    @GestureState private var isTouching = false

    var body: some View {
        ZStack(alignment: .bottom) {
            fade
            spinZone
            words
        }
        .onAppear { model.start(page: page, flow: flow, layer: layer, isCalm: calm) }
        .task {
            model.start(page: page, flow: flow, layer: layer, isCalm: calm)
            await model.showHow()
        }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { model.stop() }
        }
        .onDisappear { model.stop() }
        .sheet(isPresented: $isWheelOpen, onDismiss: { model.isWheelOpen = false }) {
            OBTimeWheel(title: label, minutes: model.wrapped) { picked in
                isWheelOpen = false
                model.pick(picked)
            }
            .environment(\.ob, m)
        }
    }

    // MARK: Words

    private var label: String {
        switch page {
        case .wake: "Wake up"
        case .train: "Gym time"
        default: "Bedtime"
        }
    }

    private var question: String {
        switch page {
        case .wake: return "And when does it start?"
        case .train: return "Now give the gym its time."
        default:
            let name = flow.answers.trimmedName
            return name.isEmpty ? "When does your day end?" : "When does your day end, \(name)?"
        }
    }

    private var line: String {
        switch page {
        case .wake:
            return "\(OnboardingAnswers.duration(model.sleepShown)) of sleep"
        case .train:
            return model.gapShown <= 120
                ? "Your wake-up alarm is also your gym alarm."
                : "You wake up as normal. A second alarm tells you when to go."
        default:
            return "Your apps rest when you do."
        }
    }

    private var words: some View {
        OBPageBody(alignment: .center) {
            OBHeadline(question, style: OBTextStyle(size: 3.25, alignment: .center), item: 0)
                .allowsHitTesting(false)
            bigTime
                .obItem(1)
                .padding(.top, m.r(2.6))
            OBParagraph(line, item: 2, alignment: .center)
                .monospacedDigit()
                .padding(.top, m.r(0.8))
                .allowsHitTesting(false)
        }
    }

    private var bigTime: some View {
        let parts = OnboardingAnswers.clockParts(model.wrapped)
        return Button {
            openWheel()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: m.r(0.7)) {
                Text(parts.time)
                    .font(.ob(m.r(8.4), 750))
                    .tracking(-0.03 * m.r(8.4))
                    .monospacedDigit()
                if !parts.half.isEmpty {
                    Text(parts.half)
                        .font(.ob(m.r(2.6), 650))
                        .tracking(-0.02 * m.r(2.6))
                        .opacity(0.7)
                }
            }
            .foregroundStyle(tone.text)
            .lineLimit(1)
            .fixedSize()
            .frame(height: m.r(8.4))
            .padding(.vertical, m.r(0.4))
            .padding(.horizontal, m.r(1))
            .contentShape(.rect)
        }
        .buttonStyle(OBPressStyle())
        .accessibilityLabel(label)
        .accessibilityValue(OnboardingAnswers.clock(model.wrapped))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.step(5)
            case .decrement: model.step(-5)
            @unknown default: break
            }
        }
    }

    private func openWheel() {
        guard !layer.isLeaving else { return }
        OBFeedback.tap()
        model.willOpenWheel()
        isWheelOpen = true
    }

    // MARK: The wheel under the finger

    /// From 44% of the height down to the bottom.
    private var spinZone: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: m.size.height * 0.44)
                .allowsHitTesting(false)
            Color.clear
                .contentShape(.rect)
                .gesture(spin)
                .accessibilityHidden(true)
        }
        .onChange(of: isTouching) { _, isDown in
            if !isDown { model.letGo() }
        }
    }

    private var spin: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(OBStageSpace.name))
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in model.finger(at: value.location) }
            .onEnded { _ in model.letGo() }
    }

    /// The bottom of the page sinks behind the button.
    private var fade: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: tone.background.opacity(0), location: 0),
                Gradient.Stop(color: tone.background, location: 0.6),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: m.r(24))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The spin

/// One clock: a minute value that never wraps, and the dial that follows it.
@Observable
@MainActor
private final class OBSpinModel {
    /// The five-minute mark on show.
    private(set) var shown = 0
    @ObservationIgnored var isWheelOpen = false

    /// The minute value, and the extra turn that takes the short way in.
    private let minute = OBDriver(0)
    private let extra = OBDriver(0)

    @ObservationIgnored private var flow: OBFlow?
    @ObservationIgnored private var layer: OBLayer?
    @ObservationIgnored private var page: OBPage = .bed
    @ObservationIgnored private var isCalm = false

    @ObservationIgnored private var low: Double = 0
    @ObservationIgnored private var high: Double = 0
    @ObservationIgnored private var goal: Double = 0
    @ObservationIgnored private var bedMinute: Double = 0
    @ObservationIgnored private var arrivesByValue = false

    @ObservationIgnored private var hasMoved = false
    @ObservationIgnored private var isByFinger = false
    @ObservationIgnored private var isAtEnd = false
    @ObservationIgnored private var saved: Int?
    @ObservationIgnored private var grip: Grip?
    @ObservationIgnored private var notches = OBNotches(step: 5, bigEvery: 12)

    @ObservationIgnored private var isShowing = false
    @ObservationIgnored private var showing: Task<Void, Never>?

    private struct Grip {
        var angle: Double
        var raw: Double
        var samples: [(time: Double, raw: Double)] = []
    }

    /// Minutes after midnight.
    var wrapped: Int { ((shown % 1440) + 1440) % 1440 }
    var sleepShown: Int { shown - Int(bedMinute) }
    var gapShown: Int {
        guard let flow else { return 0 }
        return shown - (Int(bedMinute) + flow.answers.sleep)
    }

    private var channel: OBDial.Channel {
        switch page {
        case .wake: .wake
        case .train: .train
        default: .bed
        }
    }

    // MARK: Arriving

    func start(page: OBPage, flow: OBFlow, layer: OBLayer, isCalm: Bool) {
        guard self.flow == nil, !layer.isLeaving else { return }
        self.flow = flow
        self.layer = layer
        self.page = page
        self.isCalm = isCalm
        minute.isCalm = isCalm
        extra.isCalm = isCalm

        let answers = flow.answers
        let isForward = layer.direction > 0
        let bed = Double(answers.bed < 720 ? answers.bed + 1440 : answers.bed)
        bedMinute = bed
        var from: Double?

        switch page {
        case .wake:
            var sleep = answers.sleep
            if sleep < OnboardingAnswers.minimumSleep || sleep > OnboardingAnswers.maximumSleep {
                sleep = 465
                flow.answers.wake = (Int(bed) + sleep) % 1440
            }
            flow.dial.set(.bed, bed)
            low = bed + Double(OnboardingAnswers.minimumSleep)
            high = bed + Double(OnboardingAnswers.maximumSleep)
            goal = bed + Double(sleep)
            // The night grows out of bedtime.
            if isForward { from = bed + 1 }

        case .train:
            let wake = bed + Double(answers.sleep)
            let session = Double(answers.session)
            low = wake + 10
            high = bed + 1440 - session - 30
            var gym = Double(answers.gym)
            while gym < low { gym += 1440 }
            if !answers.hasPlacedGym || gym > high { gym = min(wake + 60, high) }
            goal = min(max(gym, low), high)
            flow.answers.gym = Int(goal) % 1440
            flow.dial.spring([.bed: bed, .wake: wake], 0.3)
            flow.dial.set(.session, session)
            // The gym bar slides in after the night.
            if isForward { from = wake - 39 - session / 2 }

        default:
            if isForward {
                flow.dial.set(.bed, bed)
                flow.dial.set(.wake, bed + 1)
            } else {
                flow.dial.spring([.wake: bed + 1], 0.9)
            }
            flow.dial.set(.train, bed + 600)
            // A night set elsewhere outside 6 PM to 5 AM is still shown as it is.
            low = min(1080, bed)
            high = max(1740, bed)
            goal = bed
        }

        flow.isClockHintShown = true
        arrivesByValue = from != nil
        minute.onFrame = { [weak self] _ in self?.draw() }
        extra.onFrame = { [weak self] _ in self?.draw() }

        if let from {
            minute.set(from)
            minute.spring(to: goal, 1.55, 1, delay: 0.18)
        } else {
            // Turning back takes the short way.
            let end = angle(for: goal)
            var offset = flow.dial.nearest(flow.dial[.angle], to: end) - end
            if abs(offset) < 1 { offset = 0 }
            minute.set(goal)
            extra.set(offset)
            draw()
            extra.spring(to: 0, 1.05, 0.95)
        }
    }

    func stop() {
        showing?.cancel()
        isShowing = false
        grip = nil
        minute.stop()
        extra.stop()
        minute.onFrame = nil
        extra.onFrame = nil
    }

    // MARK: Drawing

    /// Keeps the time on show under the finger's side of the dial.
    private func angle(for value: Double) -> Double {
        var focus: Double = 0
        if let flow {
            switch page {
            case .wake: focus = -39 * min(max((value - flow.dial[.bed]) / 90, 0), 1)
            case .train: focus = flow.dial[.session] / 2
            default: break
            }
        }
        return -(value + focus) / 4
    }

    private func snapped(_ value: Double) -> Double {
        min(max((value / 5).rounded() * 5, low), high)
    }

    private func draw() {
        guard let flow, let layer, !layer.isLeaving else { return }
        let value = minute.value
        flow.dial.set(.angle, angle(for: value) + extra.value)
        flow.dial.set(channel, value)
        if page == .bed, hasMoved || isShowing { flow.dial.set(.wake, value + 1) }

        let now = Int(snapped(value))
        if now != shown { shown = now }
        if hasMoved, saved != now {
            saved = now
            save(now)
        }
        // Half a step ahead, so the click lands when the number changes.
        notches.move(to: min(max(value, low), high) + 2.5, isAudible: hasMoved)
        if isByFinger { noteEnd(value) }
        if isShowing, !hasMoved { flow.finger = OBFinger(point: fingerSpot()) }
    }

    private func save(_ value: Int) {
        guard let flow else { return }
        let time = ((value % 1440) + 1440) % 1440
        switch page {
        case .wake: flow.answers.wake = time
        case .train: flow.answers.gym = time
        default: flow.answers.bed = time
        }
    }

    private func isEnd(_ value: Double) -> Bool {
        value <= low + 0.5 || value >= high - 0.5
    }

    private func noteEnd(_ value: Double) {
        let now = isEnd(value)
        if now, !isAtEnd { OBFeedback.boundary() }
        isAtEnd = now
    }

    // MARK: The finger

    /// Degrees around the middle of the dial.
    private func degrees(_ point: CGPoint) -> Double {
        guard let flow else { return 0 }
        let dx = Double(point.x) - flow.dial[.x]
        let dy = Double(point.y) - flow.dial[.y]
        return atan2(dy, dx) * 180 / .pi
    }

    private func rubber(_ value: Double) -> Double {
        if value < low { return low - (1 - 1 / ((low - value) / 260 * 0.55 + 1)) * 90 }
        if value > high { return high + (1 - 1 / ((value - high) / 260 * 0.55 + 1)) * 90 }
        return value
    }

    /// Gym time moved by hand stays put from now on.
    private func placeGym() {
        if page == .train { flow?.answers.hasPlacedGym = true }
    }

    func finger(at point: CGPoint) {
        guard let flow, let layer, !layer.isLeaving else { return }
        if var held = grip {
            let now = degrees(point)
            var turn = now - held.angle
            turn -= (turn / 360).rounded() * 360
            held.angle = now
            held.raw -= turn * 4
            held.samples.append((time: CACurrentMediaTime(), raw: held.raw))
            if held.samples.count > 6 { held.samples.removeFirst() }
            grip = held
            minute.set(rubber(held.raw))
        } else {
            placeGym()
            endShow()
            flow.teach("clock")
            flow.isClockHintShown = false
            minute.stop()
            hasMoved = true
            isByFinger = true
            isAtEnd = isEnd(minute.value)
            grip = Grip(angle: degrees(point), raw: minute.value)
            OBFeedback.grab()
            draw()
        }
    }

    func letGo() {
        guard let held = grip else { return }
        grip = nil
        guard let layer, !layer.isLeaving else { return }
        var speed: Double = 0
        if let first = held.samples.first, let last = held.samples.last,
           last.time > first.time, CACurrentMediaTime() - last.time < 0.06 {
            speed = (last.raw - first.raw) / (last.time - first.time)
        }
        minute.spring(to: snapped(minute.value + speed * 0.18), 0.5, 1, velocity: speed)
        OBFeedback.release()
    }

    // MARK: Without the finger

    private func move(to value: Double, _ response: Double) {
        guard let layer, !layer.isLeaving else { return }
        placeGym()
        endShow()
        hasMoved = true
        isByFinger = false
        minute.spring(to: min(max(value, low), high), response)
    }

    /// VoiceOver: five minutes at a time.
    func step(_ minutes: Int) {
        let now = hasMoved ? snapped(minute.target) : goal
        move(to: now + Double(minutes), 0.3)
    }

    func willOpenWheel() {
        isWheelOpen = true
        endShow()
        placeGym()
    }

    func pick(_ picked: Int) {
        var value = Double(picked)
        while value < low { value += 1440 }
        guard value <= high else {
            flow?.show(page == .wake ? "Sleep must be 5 to 12 hours." : "That runs into your night.")
            return
        }
        move(to: value, 0.7)
    }

    // MARK: Showing how

    func showHow() async {
        guard let flow else { return }
        await flow.coach(
            "clock",
            after: arrivesByValue ? 2.3 : 1.5,
            every: 1.2,
            isWanted: { [weak self] in self?.isWantingShow ?? false },
            move: { [weak self] turn in self?.showTurn(turn) }
        )
    }

    private var isWantingShow: Bool {
        guard let flow, let layer else { return false }
        return !layer.isLeaving && flow.page == page && !hasMoved && !isWheelOpen
    }

    private func fingerSpot() -> CGPoint {
        guard let flow else { return .zero }
        let radius = flow.dial.target(.z) * 0.288 - Double(flow.metrics.r(2.6))
        let angle = (-66 - (minute.value - goal) / 4) * .pi / 180
        return CGPoint(x: flow.dial.target(.x) + radius * cos(angle), y: flow.dial.target(.y) + radius * sin(angle))
    }

    /// One swing out and back, with the ghost finger on the ring.
    private func showTurn(_ turn: Int) {
        guard let flow else { return }
        if isCalm {
            // No travel: the hint blinks instead.
            flow.isClockHintShown = false
            showing = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.26))
                guard !Task.isCancelled, let self, isWantingShow else { return }
                flow.isClockHintShown = true
            }
            return
        }
        isShowing = true
        let swing: Double = goal + 72 <= high ? 72 : -72
        flow.finger = OBFinger(point: fingerSpot())
        showing?.cancel()
        showing = Task { [weak self] in
            if turn == 0 { try? await Task.sleep(for: .seconds(0.2)) }
            self?.swing(by: swing)
            try? await Task.sleep(for: .seconds(0.5))
            self?.swing(by: 0)
            guard turn > 0 else { return }
            try? await Task.sleep(for: .seconds(0.48))
            guard !Task.isCancelled else { return }
            self?.endShow()
        }
    }

    private func swing(by offset: Double) {
        guard !Task.isCancelled, let layer, !layer.isLeaving, !hasMoved else { return }
        OBFeedback.soft()
        minute.spring(to: goal + offset, 0.52, 0.9)
    }

    private func endShow() {
        showing?.cancel()
        guard isShowing else { return }
        isShowing = false
        if let layer, !layer.isLeaving { flow?.finger = nil }
    }
}

// MARK: - The time wheel

/// Apple's own wheel, for typing a time instead of spinning to it.
private struct OBTimeWheel: View {
    let title: String
    var onSet: (Int) -> Void

    @Environment(\.ob) private var m
    @State private var minutes: Int
    @State private var height: CGFloat = 360

    init(title: String, minutes: Int, onSet: @escaping (Int) -> Void) {
        self.title = title
        self.onSet = onSet
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.ob(m.r(2.2), 700))
                .tracking(-0.02 * m.r(2.2))
                .foregroundStyle(OBTone.inkColor)
                .accessibilityAddTraits(.isHeader)
            OBWheelPicker(minutes: $minutes)
                .frame(maxWidth: .infinity)
                .frame(height: 216)
                .padding(.top, m.r(1.4))
            OBSheetButton(title: "Set \(title.lowercased())") { onSet(minutes) }
                .padding(.top, m.r(1.6))
        }
        .padding(.horizontal, m.r(2.2))
        .padding(.top, m.r(3.4))
        .padding(.bottom, m.r(1.6))
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(m.r(3))
        .presentationBackground(OBTone.light.background)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }
}

/// `DatePicker` has no five-minute steps, so the wheel is UIKit's.
private struct OBWheelPicker: UIViewRepresentable {
    @Binding var minutes: Int

    func makeCoordinator() -> Coordinator { Coordinator(minutes: $minutes) }

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .time
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = 5
        // A plain clock with no summer time: the date is just a count of minutes.
        picker.timeZone = TimeZone(identifier: "UTC")
        picker.date = Date(timeIntervalSinceReferenceDate: TimeInterval(minutes * 60))
        picker.overrideUserInterfaceStyle = .light
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {}

    final class Coordinator: NSObject {
        private let minutes: Binding<Int>

        init(minutes: Binding<Int>) { self.minutes = minutes }

        @objc func changed(_ picker: UIDatePicker) {
            let total = Int((picker.date.timeIntervalSinceReferenceDate / 60).rounded())
            minutes.wrappedValue = ((total % 1440) + 1440) % 1440
        }
    }
}
