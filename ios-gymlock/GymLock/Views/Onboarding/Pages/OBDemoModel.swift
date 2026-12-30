import Observation
import QuartzCore
import SwiftUI

/// A path as evenly spaced points, to find where a finger is along it.
struct OBDemoRoute {
    let path: Path
    private let samples: [CGPoint]
    private static let count = 160

    init(_ data: String) {
        let path = OBSVGPath.path(data)
        self.path = path
        samples = Self.sample(path)
    }

    /// The point at `t` (0 to 1) of the length.
    func point(at t: Double) -> CGPoint {
        let place = min(max(t, 0), 1) * Double(Self.count)
        let low = min(Int(place), Self.count - 1)
        let mix = CGFloat(place - Double(low))
        let a = samples[low]
        let b = samples[low + 1]
        return CGPoint(x: a.x + (b.x - a.x) * mix, y: a.y + (b.y - a.y) * mix)
    }

    /// The nearest place to a finger, looking only near where it already is,
    /// so it cannot jump across a bend.
    func nearest(to finger: CGPoint, around progress: Double) -> Double {
        let count = Double(Self.count)
        let first = max(0, Int(((progress - 0.24) * count).rounded(.down)))
        let last = min(Self.count, Int((progress + 0.24) * count))
        var best = progress
        var bestDistance = CGFloat.greatestFiniteMagnitude
        var index = first
        while index <= last {
            let dx = samples[index].x - finger.x
            let dy = samples[index].y - finger.y
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                best = Double(index) / count
            }
            index += 1
        }
        return best
    }

    private static func sample(_ path: Path) -> [CGPoint] {
        var flat: [CGPoint] = []
        var current = CGPoint.zero
        path.forEach { element in
            switch element {
            case .move(let to):
                current = to
                flat.append(to)
            case .line(let to):
                current = to
                flat.append(to)
            case .quadCurve(let to, let control):
                let start = current
                for step in 1...32 {
                    let t = CGFloat(step) / 32
                    let u = 1 - t
                    let x: CGFloat = u * u * start.x + 2 * u * t * control.x + t * t * to.x
                    let y: CGFloat = u * u * start.y + 2 * u * t * control.y + t * t * to.y
                    flat.append(CGPoint(x: x, y: y))
                }
                current = to
            case .curve(let to, let first, let second):
                let start = current
                for step in 1...64 {
                    let t = CGFloat(step) / 64
                    let u = 1 - t
                    let a: CGFloat = u * u * u
                    let b: CGFloat = 3 * u * u * t
                    let c: CGFloat = 3 * u * t * t
                    let d: CGFloat = t * t * t
                    let x: CGFloat = a * start.x + b * first.x + c * second.x + d * to.x
                    let y: CGFloat = a * start.y + b * first.y + c * second.y + d * to.y
                    flat.append(CGPoint(x: x, y: y))
                }
                current = to
            case .closeSubpath:
                break
            }
        }
        var lengths: [CGFloat] = [0]
        for index in flat.indices.dropFirst() {
            lengths.append(lengths[index - 1] + hypot(flat[index].x - flat[index - 1].x, flat[index].y - flat[index - 1].y))
        }
        let total = lengths.last ?? 0
        var result: [CGPoint] = []
        var segment = 1
        for step in 0...count {
            let goal = total * CGFloat(step) / CGFloat(count)
            while segment < flat.count - 1, lengths[segment] < goal { segment += 1 }
            guard segment < flat.count else {
                result.append(current)
                continue
            }
            let span = lengths[segment] - lengths[segment - 1]
            let mix = span > 0 ? (goal - lengths[segment - 1]) / span : 0
            let a = flat[segment - 1]
            let b = flat[segment]
            result.append(CGPoint(x: a.x + (b.x - a.x) * mix, y: a.y + (b.y - a.y) * mix))
        }
        return result
    }
}

/// The lock demo: moon, then sun, then you. The night locks the apps, the gym
/// opens them.
@Observable
@MainActor
final class OBDemoModel {
    enum Phase { case night, slept, street, won }

    static let night = OBDemoRoute("M40 128C84 0 250 0 294 128")
    static let street = OBDemoRoute("M62 150H128Q136 150 136 142V104Q136 96 144 96H204Q212 96 212 88V50Q212 42 220 42H286")

    private(set) var phase: Phase = .night
    private(set) var isShut = false
    private(set) var isGripped = false
    private(set) var isDone = [false, false, false]
    private(set) var headline = ""
    private(set) var hint = ""
    private(set) var clockLine = ""
    private(set) var sleepText = ""

    /// The night, the moon-sun becoming you, the way to the gym, the check,
    /// and the tick.
    let a = OBDriver(0)
    let m = OBDriver(0)
    let b = OBDriver(0)
    let c = OBDriver(0)
    let n = OBDriver(0)
    /// Small movements on their own.
    let halo = OBDriver(1)
    let lockKick = OBDriver(1)
    let labelKicks = [OBDriver(1), OBDriver(1), OBDriver(1)]
    let iconKicks = [OBDriver(1), OBDriver(1), OBDriver(1), OBDriver(1)]
    let wave = OBDriver(0)
    let clockFade = OBDriver(1)
    let hintFade = OBDriver(1)

    @ObservationIgnored private weak var flow: OBFlow?
    @ObservationIgnored private var isCalm = false
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isAuto = false
    /// Where the dial stood when the night was first moved.
    @ObservationIgnored private var dialStart: Double?
    @ObservationIgnored private var gripOffset = CGSize.zero
    @ObservationIgnored private var history: [(time: Double, progress: Double)] = []
    @ObservationIgnored private var isTouchDown = false
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var nightNotches = OBNotches(step: 5, bigEvery: 12)
    @ObservationIgnored private var streetNotches = OBNotches(step: 0.05, bigEvery: 5)

    private var drivers: [OBDriver] {
        [a, m, b, c, n, halo, lockKick, wave, clockFade, hintFade] + labelKicks + iconKicks
    }

    func start(flow: OBFlow, calm: Bool) {
        guard !isOn else { return }
        self.flow = flow
        isOn = true
        isCalm = calm
        for driver in drivers { driver.isCalm = calm }
        a.onFrame = { [weak self] value in self?.nightMoved(value) }
        b.onFrame = { [weak self] value in self?.streetMoved(value) }
        headline = "First, sleep on time."
        hint = "Drag the moon to morning."
        nightMoved(0)
    }

    func stop() {
        isOn = false
        tasks.forEach { $0.cancel() }
        tasks = []
        a.onFrame = nil
        b.onFrame = nil
        for driver in drivers { driver.stop() }
    }

    // MARK: Following the values

    private func nightMoved(_ raw: Double) {
        guard isOn, phase == .night, let flow else { return }
        let value = min(max(raw, 0), 1)
        let sleep = flow.answers.sleep
        let minutes = Int((Double(sleep) * value / 5).rounded()) * 5
        sleepText = minutes < 60 ? "\(minutes) min" : OnboardingAnswers.duration(minutes)
        if value < 0.004 {
            let night = flow.answers.nextDayName() == "Tomorrow" ? "Tonight" : "The night before"
            clockLine = "\(night), \(OnboardingAnswers.clock(flow.answers.bed))"
        } else {
            clockLine = OnboardingAnswers.clock(flow.answers.bed + minutes)
        }
        if value > 0.03, isGripped || isAuto {
            lock(true)
        } else if value < 0.012, isGripped {
            lock(false)
        }
        nightNotches.move(to: Double(sleep) * value, isAudible: isGripped || isAuto)
        // The dial above turns back with the night.
        if let dialStart { flow.dial.set(.angle, dialStart - value * Double(sleep) / 4) }
    }

    private func streetMoved(_ raw: Double) {
        guard isOn, phase == .street else { return }
        streetNotches.move(to: min(max(raw, 0), 1), isAudible: isGripped || isAuto)
    }

    private func lock(_ shut: Bool) {
        guard isShut != shut else { return }
        isShut = shut
        if shut { OBFeedback.lock() } else { OBFeedback.soft() }
    }

    private func finishBeat(_ index: Int) {
        isDone[index] = true
        labelKicks[index].spring(to: 1, 0.35, 0.55, velocity: 1.6)
    }

    // MARK: The finger

    private var current: (driver: OBDriver, route: OBDemoRoute)? {
        switch phase {
        case .night: (a, Self.night)
        case .street: (b, Self.street)
        default: nil
        }
    }

    /// A finger on the map, in the map's own 334 x 178 space.
    func touch(_ point: CGPoint) {
        guard isOn else { return }
        if !isTouchDown {
            isTouchDown = true
            begin(point)
        } else {
            drag(point)
        }
    }

    private func begin(_ point: CGPoint) {
        guard let now = current else { return }
        let driver = now.driver
        let marker = phase == .night ? CGPoint(x: 294, y: 128) : CGPoint(x: 286, y: 42)
        let reach: CGFloat = phase == .night ? 24 : 21
        // Tapping the end plays it by itself.
        if hypot(point.x - marker.x, point.y - marker.y) <= reach {
            auto()
            return
        }
        let you = now.route.point(at: driver.value)
        guard hypot(point.x - you.x, point.y - you.y) <= 46 else { return }
        driver.stop()
        arm()
        isGripped = true
        gripOffset = CGSize(width: you.x - point.x, height: you.y - point.y)
        history = []
        OBFeedback.soft()
    }

    private func drag(_ point: CGPoint) {
        guard isGripped, let now = current else { return }
        let driver = now.driver
        let finger = CGPoint(x: point.x + gripOffset.width, y: point.y + gripOffset.height)
        let progress = now.route.nearest(to: finger, around: driver.value)
        driver.set(progress)
        history.append((CACurrentMediaTime(), progress))
        if history.count > 6 { history.removeFirst() }
        if progress > 0.965 { end() }
    }

    /// The finger is gone: a throw that gets close enough finishes by itself.
    func lift() {
        isTouchDown = false
        guard isGripped, let driver = current?.driver else {
            isGripped = false
            return
        }
        isGripped = false
        var velocity = 0.0
        if let first = history.first, let last = history.last, last.time > first.time {
            velocity = (last.progress - first.progress) / (last.time - first.time)
        }
        let reach = min(max(driver.value + velocity * 0.22, 0), 1)
        driver.spring(to: reach > 0.86 ? 1 : reach, 0.5, 1, velocity: velocity)
        guard reach > 0.86 else { return }
        let started = phase
        after(260) { [weak self] in
            if self?.phase == started { self?.end() }
        }
    }

    private func arm() {
        guard phase == .night, dialStart == nil, let flow else { return }
        dialStart = flow.dial.nearest(flow.dial.target(.angle))
    }

    /// Plays the current beat without a drag (a tap on the end, or VoiceOver).
    func auto() {
        guard isOn, !isAuto, let driver = current?.driver else { return }
        isAuto = true
        arm()
        if phase == .night { lock(true) }
        driver.spring(to: 1, 1.5, 1)
        let started = phase
        after(950) { [weak self] in
            if self?.phase == started { self?.end() }
        }
    }

    private func end() {
        if phase == .night { slept() } else { arrive() }
    }

    // MARK: The beats

    private func slept() {
        guard phase == .night, let flow else { return }
        phase = .slept
        isGripped = false
        isAuto = false
        lock(true)
        a.spring(to: 1, 0.3, 1)
        finishBeat(0)
        OBFeedback.success()
        OBSound.dawn.play()
        let answers = flow.answers
        let isStraightToGym = answers.isWakeAndGo
        clockLine = OnboardingAnswers.clock(answers.wake)
        sleepText = OnboardingAnswers.duration(answers.sleep)
        headline = "\(OnboardingAnswers.duration(answers.sleep)) of sleep.\nNo scrolling."
        hint = isStraightToGym
            ? "Your alarm rings. Your apps stay locked."
            : "Good morning. Your apps are free until gym time."
        if !isStraightToGym {
            after(700) { [weak self] in self?.lock(false) }
        }
        after(2300) { [weak self] in self?.gymTime() }
        after(3250) { [weak self] in
            self?.phase = .street
            self?.m.set(1)
        }
    }

    private func gymTime() {
        guard let flow else { return }
        a.spring(to: 1, 0.95, 0.9)
        m.spring(to: 1, 0.95, 0.9)
        clockLine = "\(flow.answers.nextDayName()), \(OnboardingAnswers.clock(flow.answers.gym))"
        clockFade.set(0)
        clockFade.spring(to: 1, 0.4)
        headline = "It’s gym time, \(flow.answers.trimmedName)."
        hint = "Your mission: drag yourself to the gym."
        lock(true)
    }

    private func arrive() {
        guard phase == .street, let flow else { return }
        phase = .won
        isGripped = false
        isAuto = false
        b.spring(to: 1, 0.25)
        c.set(0)
        finishBeat(1)
        OBFeedback.medium()
        OBSound.drop.play()
        headline = "You’re here."
        hint = "Checking you’re at \(flow.system.gym?.name ?? "the gym")."
        after(260) { [weak self] in self?.c.spring(to: 1, 1.25) }
        after(1500) { [weak self] in self?.verified() }
        after(2100) { [weak flow] in flow?.answers.hasTriedLock = true }
    }

    private func verified() {
        finishBeat(2)
        isShut = false
        OBFeedback.unlock()
        lockKick.spring(to: 1, 0.42, 0.45, velocity: 5)
        n.spring(to: 1, 0.5)
        if !isCalm {
            wave.set(0.001)
            wave.spring(to: 1, 1.1)
        }
        for (index, kick) in iconKicks.enumerated() {
            kick.spring(to: 1, 0.38, 0.55, velocity: 2, delay: 0.09 + Double(index) * 0.07)
        }
        headline = "Mission verified.\nApps unlocked."
        hint = "We verify your session, then today counts."
    }

    // MARK: Showing how

    var isNudgeWanted: Bool {
        isOn && !isGripped && phase == .night && a.target < 0.02 && a.value < 0.05
    }

    /// The moon steps out a little and comes back.
    func nudge() {
        if isCalm {
            hintFade.spring(to: 0.3, 0.2)
            after(433) { [weak self] in self?.hintFade.spring(to: 1, 0.3) }
            return
        }
        halo.spring(to: 1.28, 0.3)
        OBFeedback.soft()
        a.spring(to: 0.15, 0.52, 0.9)
        after(480) { [weak self] in
            guard let self else { return }
            halo.spring(to: 1, 0.4)
            if !isGripped, !isAuto, phase == .night { a.spring(to: 0, 0.5, 0.75) }
        }
    }

    var isStreetNudgeWanted: Bool {
        isOn && !isGripped && !isAuto && phase == .street && b.target < 0.02 && b.value < 0.05
    }

    /// You set off for the gym, round the first corner, and come back.
    func nudgeStreet() {
        if isCalm {
            nudge()
            return
        }
        halo.spring(to: 1.5, 0.3)
        OBFeedback.soft()
        b.spring(to: 0.3, 0.6, 0.95)
        after(560) { [weak self] in
            guard let self else { return }
            halo.spring(to: 1, 0.45)
            if !isGripped, !isAuto, phase == .street { b.spring(to: 0, 0.55, 0.85) }
        }
    }

    /// Runs later, unless the page is gone. Shorter with Reduce Motion.
    private func after(_ milliseconds: Int, _ action: @escaping () -> Void) {
        let wait = isCalm ? milliseconds * 6 / 10 : milliseconds
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, self?.isOn == true else { return }
            action()
        })
    }
}
