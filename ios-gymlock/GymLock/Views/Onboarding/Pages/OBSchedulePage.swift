import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - The rules of the dial

/// Bedtime, wake-up and gym in minutes that never wrap, and the visit's length.
nonisolated struct OBAlarmTimes: Equatable, Sendable {
    var bed: Int
    var wake: Int
    var gym: Int
    var session: Int
}

/// What a finger has taken hold of.
nonisolated enum OBAlarmGrab: Equatable, Sendable {
    case bed, wake, night, gymStart, gym, gymEnd

    var isGym: Bool { self == .gymStart || self == .gym || self == .gymEnd }
}

/// The Alarm page's grabs, limits and push, with the same numbers as
/// `DayDialModel`. Plain values in and out, so it can be tested.
nonisolated enum OBAlarmDialRules {
    static let minimumSleep = 300
    static let minimumLead = 10
    static let travel = 30
    static let shortestVisit = 15
    static let longestVisit = 240

    /// One drag, always applied from the times at touch down. `delta` is the
    /// finger's travel, `pushed` how far the other bar has been pushed so far.
    static func apply(
        _ grab: OBAlarmGrab,
        delta: Int,
        base: OBAlarmTimes,
        pushed: Int
    ) -> (times: OBAlarmTimes, pushed: Int) {
        let sleep = base.wake - base.bed
        let awake = 1440 - sleep
        let gap = base.gym - base.wake
        let session = base.session
        let lead = minimumLead
        let tail = travel
        let canPush = awake - session - tail >= lead
        var next = base
        var nowPushed = pushed

        // The other bar only ever moves later.
        func push(_ contact: Int, _ ceiling: Int = Int.max) {
            nowPushed = min(max(pushed, contact, 0), max(ceiling, pushed))
        }
        func placeNight(_ shift: Int) {
            next.bed = base.bed + shift
            next.wake = base.wake + shift
        }

        switch grab {
        case .bed:
            let longest = 1440 - gap - session - tail
            next.bed = base.wake - min(max(sleep - delta, minimumSleep), max(longest, minimumSleep))

        case .wake:
            let room = max(awake - session - tail - gap, 0)
            let earliest = min(minimumSleep - sleep, 0)
            let latest = max(gap - lead + (canPush ? room : 0), 0)
            let shift = min(max(delta, earliest), latest)
            if canPush { push(shift + lead - gap, room) }
            next.wake = base.wake + shift
            next.gym = base.gym + nowPushed

        case .night:
            var earliest = gap + session + nowPushed + tail - awake
            if nowPushed == 0 { earliest = min(earliest, 0) }
            var shift = max(delta, earliest)
            if canPush {
                push(shift + lead - gap)
            } else {
                shift = min(shift, max(gap - lead, earliest))
            }
            placeNight(shift)
            next.gym = base.gym + nowPushed

        case .gymStart:
            let end = gap + session
            let longest = max(min(longestVisit, end - lead), shortestVisit)
            let length = min(max(end - (gap + delta), shortestVisit), longest)
            next.session = length
            next.gym = base.wake + end - length

        case .gym:
            var earliest = nowPushed + lead - gap
            if nowPushed == 0 { earliest = min(earliest, 0) }
            var shift = max(delta, earliest)
            if canPush {
                push(gap + shift + session + tail - awake)
            } else {
                shift = min(shift, max(awake - session - tail - gap, earliest))
            }
            placeNight(nowPushed)
            next.gym = base.gym + shift

        case .gymEnd:
            let most = max(gap - lead, 0)
            var length = min(max(session + delta, shortestVisit), longestVisit)
            length = min(length, max(awake - gap - tail + most, session))
            push(gap + length + tail - awake, most)
            next.session = length
            placeNight(nowPushed)
        }

        return (next, nowPushed)
    }

    /// What a touch takes hold of. `minute` is where on the clock it landed,
    /// `distance` how far from the middle, `size` the dial's diameter, both
    /// in points. Nil when it missed the ring.
    static func grab(minute: Double, distance: Double, size: Double, times: OBAlarmTimes) -> OBAlarmGrab? {
        let radius = 0.41 * size
        guard radius > 0 else { return nil }
        let perPoint = 1440 / (2 * Double.pi * radius)
        let width = 0.18 * size * 0.774
        let cap = width / 2 * perPoint
        let half = max(22, width / 2 + max(4, size * 0.015))
        guard abs(distance - radius) <= half else { return nil }
        let tolerance = max(30, 2 * half * perPoint)
        let slop = max(8, 2 * half * 0.25 * perPoint)

        // A short bar is drawn longer than it is, and the finger goes by what it sees.
        func drawn(_ start: Int, _ length: Int, _ first: OBAlarmGrab, _ middle: OBAlarmGrab, _ last: OBAlarmGrab) -> OBAlarmBar {
            let from = Double(start)
            let span = Double(length)
            if span >= 2 * cap * 1.14 {
                return OBAlarmBar(start: from, length: span, first: first, middle: middle, last: last)
            }
            return OBAlarmBar(start: from + span / 2 - cap * 1.14, length: cap * 2.28, first: first, middle: middle, last: last)
        }
        func wrapped(_ value: Double) -> Double {
            let rest = value.truncatingRemainder(dividingBy: 1440)
            return rest < 0 ? rest + 1440 : rest
        }

        let bars: [OBAlarmBar] = [
            drawn(times.gym, times.session, .gymStart, .gym, .gymEnd),
            drawn(times.bed, times.wake - times.bed, .bed, .night, .wake),
        ]
        var body: OBAlarmGrab?
        for bar in bars {
            let into = wrapped(minute - bar.start)
            guard into <= bar.length else { continue }
            let end = max(1, min(tolerance, bar.length / 3))
            if into <= end { return bar.first }
            if into >= bar.length - end { return bar.last }
            if body == nil { body = bar.middle }
        }
        if let body { return body }

        var best: OBAlarmGrab?
        var nearest = slop
        for bar in bars {
            let ends: [(Double, OBAlarmGrab)] = [(bar.start, bar.first), (bar.start + bar.length, bar.last)]
            for (point, grab) in ends {
                var away = wrapped(minute - point)
                away = min(away, 1440 - away)
                if away <= nearest {
                    nearest = away
                    best = grab
                }
            }
        }
        return best
    }
}

/// One bar as a finger sees it, with what each part of it takes hold of.
private nonisolated struct OBAlarmBar {
    var start: Double
    var length: Double
    var first: OBAlarmGrab
    var middle: OBAlarmGrab
    var last: OBAlarmGrab
}

// MARK: - The page

/// The real Alarm page card, with the answers already on it.
struct OBSchedulePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var model = OBScheduleModel()
    /// Goes back to false even when iOS takes the touch away.
    @GestureState private var isTouching = false

    private static let slotHeight: CGFloat = 29.4
    private static let border = Color(white: 232 / 255)

    var body: some View {
        OBPageBody {
            OBHeadline("Your schedule is set.", style: OBTextStyle(size: 3.1, alignment: .center), item: 0)
            card
                .padding(.top, m.r(1.8))
            repeatRow
                .obItem(2)
                .padding(.top, m.r(1))
            OBSayLine(text: hint, size: 1.45)
                .frame(maxWidth: .infinity)
                .obItem(3)
                .padding(.top, m.r(1.3))
        }
        .onAppear { model.start(flow: flow, layer: layer) }
        .task { await model.showHow(isCalm: calm) }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { model.stop() }
        }
        .onDisappear { model.stop() }
    }

    private var hint: String {
        model.hasDragged ? "You’ll find this in Profile, under Alarm." : "This is your Alarm page. Drag either arc."
    }

    // MARK: Card

    /// The slot is laid over the card after its arrival motion, so the dial is
    /// told where it will really be.
    private var card: some View {
        VStack(spacing: 0) {
            header
                .frame(height: m.r(6.4), alignment: .top)
            Color.clear
                .frame(height: m.r(Self.slotHeight))
                .padding(.top, m.r(0.6))
                .padding(.bottom, m.r(1))
            summary
        }
        .padding(.horizontal, m.r(1.7))
        .padding(.top, m.r(1.7))
        .padding(.bottom, m.r(1.6))
        .background {
            RoundedRectangle(cornerRadius: m.r(2.4), style: .continuous)
                .fill(.white)
                .shadow(color: .black.opacity(0.06), radius: m.r(1.5), y: m.r(1))
        }
        .overlay {
            RoundedRectangle(cornerRadius: m.r(2.4), style: .continuous)
                .strokeBorder(Self.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .obItem(1)
        .overlay(alignment: .top) {
            slot
                .frame(height: m.r(Self.slotHeight))
                .obAnchor(.dialSlot)
                .padding(.horizontal, m.r(1.7))
                .padding(.top, m.r(1.7 + 6.4 + 0.6))
        }
    }

    private var header: some View {
        let isGym = model.isGymHead
        let times = model.times
        let row = HStack(alignment: .top, spacing: 0) {
            if isGym {
                side(.gymFill, "gym", times.gym, "arrive", isTrailing: false)
            } else {
                side(.bedFill, "bedtime", times.bed, "tonight", isTrailing: false)
            }
            Spacer(minLength: 0)
            if isGym {
                side(.doneFill, "done", times.gym + times.session, OnboardingAnswers.duration(times.session), isTrailing: true)
            } else {
                side(.alarmSmallFill, "wake up", times.wake, "tomorrow", isTrailing: true)
            }
        }
        return ZStack(alignment: .top) {
            row
                .id(isGym)
                .transition(headerSwap)
        }
        .animation(.ob(0.3), value: isGym)
    }

    private var headerSwap: AnyTransition {
        guard !calm else { return .opacity }
        return .asymmetric(insertion: AnyTransition.offset(y: m.px(6)).combined(with: .opacity), removal: .identity)
    }

    private func side(_ icon: OBIcon, _ name: String, _ minutes: Int, _ word: String, isTrailing: Bool) -> some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 0) {
            HStack(spacing: m.r(0.5)) {
                OBIconView(icon: icon, size: m.r(1.5))
                Text(name).font(.ob(m.r(1.25), 600))
            }
            .foregroundStyle(tone.secondary)
            Text(OnboardingAnswers.clock(minutes))
                .font(.ob(m.r(2.5), 750))
                .tracking(-0.03 * m.r(2.5))
                .monospacedDigit()
                .foregroundStyle(model.isGymHead ? OBTone.coral : tone.text)
                .lineLimit(1)
                .fixedSize()
                .frame(height: m.r(3.125))
            Text(word)
                .font(.ob(m.r(1.25), 500))
                .foregroundStyle(Color(white: 140 / 255))
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: some View {
        VStack(spacing: 0) {
            Text(summaryTitle)
                .font(.ob(m.r(2.1), 750))
                .tracking(-0.025 * m.r(2.1))
                .monospacedDigit()
                .foregroundStyle(tone.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(summaryLine)
                .font(.ob(m.r(1.35), 500))
                .foregroundStyle(tone.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var summaryTitle: String {
        let times = model.times
        return model.isGymHead
            ? "\(OnboardingAnswers.duration(times.session)) at the gym"
            : "\(OnboardingAnswers.duration(times.wake - times.bed)) of sleep"
    }

    private var summaryLine: String {
        let times = model.times
        if model.isGymHead {
            return times.gym - times.wake <= 120
                ? "gym by \(OnboardingAnswers.clock(times.gym)). apps lock when the alarm rings."
                : "a second alarm tells you when to go."
        }
        let sleep = times.wake - times.bed
        if sleep < 360 { return "that’s a short night. the alarm won’t care." }
        if sleep >= 420 { return "this schedule gives you a full night." }
        return "a bit under seven hours. workable."
    }

    // MARK: Repeat

    private var repeatText: String {
        let days = flow.answers.orderedDays
        if days.count == 7 { return "every day" }
        return days.map { $0.obShort.lowercased() }.joined(separator: " · ")
    }

    private var repeatRow: some View {
        HStack(spacing: m.r(1)) {
            Text("alarm repeat")
                .font(.ob(m.r(1.5), 650))
                .foregroundStyle(tone.text)
            Spacer(minLength: 0)
            Text(repeatText)
                .font(.ob(m.r(1.4), 500))
                .foregroundStyle(tone.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.vertical, m.r(1.35))
        .padding(.horizontal, m.r(1.7))
        .background {
            RoundedRectangle(cornerRadius: m.r(1.8), style: .continuous).fill(.white)
        }
        .overlay {
            RoundedRectangle(cornerRadius: m.r(1.8), style: .continuous).strokeBorder(Self.border, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: The dial's place

    /// The dial is drawn above the page and takes no touches, so the finger is
    /// read here.
    private var slot: some View {
        VStack(spacing: 0) {
            voice("Sleep", sleepValue, grab: .night)
            voice("Gym", gymValue, grab: .gym)
        }
        .contentShape(.rect)
        .gesture(drag)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { model.slot = $0 }
        .onChange(of: isTouching) { _, isDown in
            if !isDown { model.letGo() }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(OBStageSpace.name))
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in model.finger(at: value.location) }
            .onEnded { _ in model.letGo() }
    }

    private var sleepValue: String {
        let times = model.times
        return "\(OnboardingAnswers.clock(times.bed)) to \(OnboardingAnswers.clock(times.wake)), \(OnboardingAnswers.duration(times.wake - times.bed))"
    }

    private var gymValue: String {
        let times = model.times
        return "\(OnboardingAnswers.clock(times.gym)) to \(OnboardingAnswers.clock(times.gym + times.session))"
    }

    private func voice(_ label: String, _ value: String, grab: OBAlarmGrab) -> some View {
        Color.clear
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.step(grab, by: 5)
                case .decrement: model.step(grab, by: -5)
                @unknown default: break
                }
            }
    }
}

// MARK: - What the fingers do

@Observable
@MainActor
private final class OBScheduleModel {
    private(set) var times = OBAlarmTimes(bed: 1350, wake: 1815, gym: 1875, session: 60)
    private(set) var isGymHead = false
    private(set) var hasDragged = false
    /// Where the dial sits, in stage points.
    @ObservationIgnored var slot: CGRect = .zero

    /// How far the ghost finger has slid the gym arc.
    private let ghost = OBDriver(0, tolerance: 0.05)

    @ObservationIgnored private var flow: OBFlow?
    @ObservationIgnored private var layer: OBLayer?
    @ObservationIgnored private var hold: Hold?
    /// The touch landed beside the ring and stays ignored until it lifts.
    @ObservationIgnored private var isMissed = false
    @ObservationIgnored private var canShow = true
    @ObservationIgnored private var isShowing = false

    private struct Hold {
        var grab: OBAlarmGrab
        var minute: Double
        var base: OBAlarmTimes
        var travel: Double = 0
        var pushed = 0
        var last = 0
    }

    func start(flow: OBFlow, layer: OBLayer) {
        guard self.flow == nil, !layer.isLeaving else { return }
        self.flow = flow
        self.layer = layer
        let answers = flow.answers
        let bed = answers.bed < 720 ? answers.bed + 1440 : answers.bed
        let wake = bed + answers.sleep
        var gym = answers.gym
        while gym < wake { gym += 1440 }
        times = OBAlarmTimes(bed: bed, wake: wake, gym: gym, session: answers.session)
        send(0.35)
        ghost.onFrame = { [weak self] value in self?.slide(value) }
    }

    func stop() {
        canShow = false
        isShowing = false
        hold = nil
        ghost.stop()
        ghost.onFrame = nil
    }

    private var isLive: Bool {
        guard let layer else { return false }
        return !layer.isLeaving
    }

    private func send(_ response: Double) {
        flow?.dial.spring(
            [
                .bed: Double(times.bed), .wake: Double(times.wake),
                .train: Double(times.gym), .session: Double(times.session),
            ],
            response
        )
    }

    // MARK: Drag

    func finger(at point: CGPoint) {
        guard isLive, !isMissed, slot.height > 0 else { return }
        let dx = Double(point.x - slot.midX)
        let dy = Double(point.y - slot.midY)
        let minute = ((atan2(dy, dx) * 180 / .pi + 90) * 4 + 1440).truncatingRemainder(dividingBy: 1440)

        guard var held = hold else {
            guard let grab = OBAlarmDialRules.grab(minute: minute, distance: hypot(dx, dy), size: Double(slot.height), times: times) else {
                isMissed = true
                return
            }
            endShow()
            isGymHead = grab.isGym
            hold = Hold(grab: grab, minute: minute, base: times)
            OBFeedback.grab()
            return
        }

        var turn = minute - held.minute
        turn -= (turn / 1440).rounded() * 1440
        held.minute = minute
        held.travel += turn
        let delta = Int((held.travel / 5).rounded()) * 5
        guard delta != held.last else {
            hold = held
            return
        }
        held.last = delta
        let result = OBAlarmDialRules.apply(held.grab, delta: delta, base: held.base, pushed: held.pushed)
        if result.pushed > held.pushed {
            OBFeedback.contact()
        } else if delta % 60 == 0 {
            OBFeedback.bigNotch()
        } else {
            OBFeedback.notch()
        }
        held.pushed = result.pushed
        hold = held
        times = result.times
        send(0.14)
    }

    func letGo() {
        isMissed = false
        guard hold != nil else { return }
        hold = nil
        guard isLive else { return }
        OBFeedback.release()
        finish()
    }

    /// VoiceOver: the whole block moves five minutes.
    func step(_ grab: OBAlarmGrab, by minutes: Int) {
        guard isLive, hold == nil else { return }
        endShow()
        let result = OBAlarmDialRules.apply(grab, delta: minutes, base: times, pushed: 0)
        isGymHead = grab.isGym
        if result.pushed > 0 { OBFeedback.contact() } else { OBFeedback.notch() }
        times = result.times
        send(0.14)
        finish()
    }

    private func finish() {
        store()
        guard !hasDragged else { return }
        hasDragged = true
        UIAccessibility.post(notification: .announcement, argument: "You’ll find this in Profile, under Alarm.")
    }

    private func store() {
        guard let flow else { return }
        func wrapped(_ value: Int) -> Int { ((value % 1440) + 1440) % 1440 }
        var answers = flow.answers
        // A gym time moved here was placed by them, so going back keeps it.
        if wrapped(times.gym) != answers.gym { answers.hasPlacedGym = true }
        answers.bed = wrapped(times.bed)
        answers.wake = wrapped(times.wake)
        answers.gym = wrapped(times.gym)
        answers.session = times.session
        flow.answers = answers
    }

    // MARK: Showing how

    /// A finger slides the gym arc, puts it back, and does it once more.
    func showHow(isCalm: Bool) async {
        await wait(1.25)
        guard canGoOn, !isCalm, let flow, !flow.isTaught("arc") else { return }
        flow.teach("arc")
        ghost.isCalm = isCalm
        isShowing = true
        flow.finger = OBFinger(point: ghostPoint(0), isPressed: false, isOnLight: true)

        await wait(0.42)
        guard canGoOn else { return }
        flow.finger = OBFinger(point: ghostPoint(0), isPressed: true, isOnLight: true)
        OBFeedback.grab()

        await wait(0.18)
        guard canGoOn else { return }
        let reach = Double(min(75, times.bed + 1440 - 30 - times.session - times.gym))
        let moves: [(to: Double, response: Double, then: Double)] = [
            (reach, 0.75, 0.9), (0, 0.6, 0.64), (reach, 0.6, 0.68), (0, 0.6, 0.68),
        ]
        for move in moves {
            ghost.spring(to: move.to, move.response)
            await wait(move.then)
            guard canGoOn else { return }
        }
        OBFeedback.release()
        flow.finger = nil
        isShowing = false
        canShow = false
    }

    private var canGoOn: Bool {
        !Task.isCancelled && canShow && hold == nil && isLive && flow?.page == .sched
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// The middle of the gym arc, slid along by `offset` minutes.
    private func ghostPoint(_ offset: Double) -> CGPoint {
        let middle = Double(times.gym) + offset + Double(times.session) / 2
        let angle = (middle / 4 - 90) * .pi / 180
        let radius = 0.41 * Double(slot.height)
        return CGPoint(x: Double(slot.midX) + radius * cos(angle), y: Double(slot.midY) + radius * sin(angle))
    }

    private func slide(_ offset: Double) {
        guard isShowing, hold == nil, isLive else { return }
        flow?.dial.set(.train, Double(times.gym) + offset)
        flow?.finger = OBFinger(point: ghostPoint(offset), isPressed: true, isOnLight: true)
    }

    /// Their own finger ends the show at once.
    private func endShow() {
        canShow = false
        ghost.stop()
        guard isShowing else { return }
        isShowing = false
        flow?.finger = nil
        flow?.dial.spring([.train: Double(times.gym)], 0.3)
    }
}
