import Observation
import SwiftUI

/// What the button at the bottom says and does on a page.
struct OBFoot {
    var title: String
    var isEnabled = true
    /// Pressed and held for a second instead of tapped.
    var isHold = false
    var isBusy = false
    var note = ""
    var secondary: [Link] = []
    var action: () -> Void

    struct Link: Identifiable {
        var title: String
        var action: () -> Void
        var id: String { title }
    }
}

/// Places on a page that other things need to find.
nonisolated enum OBAnchorKey: Hashable, Sendable {
    /// The first thing under the hanging dial.
    case hang
    case chain, missRing, dialSlot, visitRing, emblemSlot
    case echo, field, reason
    case button
}

/// Text on its way from one page to the next.
struct OBFlyer: Identifiable {
    let id = UUID()
    var text: String
    var from: CGRect
    /// Sizes and weights in points.
    var fromSize: CGFloat
    var toSize: CGFloat
    var weight: CGFloat
    var target: OBAnchorKey
    /// Several lines, laid out like the headline it becomes.
    var style: OBTextStyle?
    var opacity: Double
}

/// Something the button asks the page itself to play.
struct OBSignal: Equatable {
    enum Kind: Equatable {
        case greet, tell, takeBack, saveReason, useThreeDays
        case recordAgain, keepVideo, commit, paid
    }
    let id = UUID()
    let kind: Kind
}

/// The onboarding's one brain: which page is up, what was answered, and what
/// the button does.
@Observable
@MainActor
final class OBFlow {
    // MARK: State

    var answers: OnboardingAnswers { didSet { if answers != oldValue { save() } } }
    private(set) var page: OBPage
    private(set) var layers: [OBLayer] = []
    var metrics: OBMetrics = .placeholder { didSet { if metrics != oldValue { dial.metrics = metrics; dial.pose(for: page, anchors: anchors) } } }
    private(set) var anchors: [OBAnchorKey: CGRect] = [:]
    var footHeight: CGFloat = 0
    var flyer: OBFlyer?
    var toast: String?
    private(set) var signal: OBSignal?
    /// Text for the name greeting and the reason is on its way: no button.
    var isPlayingText = false

    /// How far the "Hold to commit" button is filled, 0 to 1.
    let hold = OBHold()
    /// The commit button presses itself for a moment, to show how.
    var holdNudge = false
    private(set) var isPassingWall = false
    /// The stone has come together, so the commit button may show.
    var isStoneReady = false
    /// Set once the promise is made.
    var hasCommitted = false
    /// Apple's rating pop-up was asked for and has not been answered yet.
    var isWaitingForRating = false
    /// The ghost finger that shows how a control moves, in stage points.
    var finger: OBFinger?
    /// The short line under a big clock.
    var isClockHintShown = false
    /// How much of the screen the keyboard covers.
    var keyboardHeight: CGFloat = 0

    /// Live state of single pages the button depends on.
    var recorder: OBRecorderState = .ready
    var isSheetOpen = false
    /// The one-time offer.
    var offerEndsAt: Date? { didSet { save() } }

    @ObservationIgnored let dial = OBDial()
    @ObservationIgnored let system: OBSystem
    @ObservationIgnored let shop: MembershipStore

    /// Pages whose button already waited once.
    private(set) var seen: Set<OBPage> = []
    /// Kinds of control whose movement was already shown.
    @ObservationIgnored private var taught: Set<String> = []
    private(set) var gateStartedAt: Date?

    @ObservationIgnored private var gate: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var isCalm = false { didSet { dial.isCalm = isCalm } }
    @ObservationIgnored var onFinish: () -> Void = {}
    /// They go on without a plan.
    @ObservationIgnored var onLeave: () -> Void = {}
    /// Opened over Home instead of from the first page: only the price and,
    /// where it was never done, the setup.
    @ObservationIgnored let isOverHome: Bool

    /// The price page over Home, with the plan they already made.
    init(overHome page: OBPage, system: OBSystem, shop: MembershipStore) {
        isOverHome = true
        defaults = .standard
        self.system = system
        self.shop = shop
        self.page = page
        answers = OnboardingAnswers(plan: system.store)
        layers = [OBLayer(page: page, direction: 1, isSameTone: true)]
    }

    init(system: OBSystem, shop: MembershipStore, defaults: UserDefaults = .standard) {
        isOverHome = false
        self.system = system
        self.shop = shop
        self.defaults = defaults
        let draft = OnboardingDraft.load(defaults)
        answers = draft?.answers ?? OnboardingAnswers()
        let saved = draft.flatMap { OBPage(rawValue: $0.page) } ?? .chains
        #if DEBUG
        page = OBDebug.opensExactly ?? saved.resumePoint
        #else
        page = saved.resumePoint
        #endif
        offerEndsAt = draft?.offerEndsAt
        // Someone who comes back has seen what they already passed.
        if let index = OBPage.allCases.firstIndex(of: page) {
            seen = Set(OBPage.allCases.prefix(index))
        }
        layers = [OBLayer(page: page, direction: 1, isSameTone: true)]
    }

    // MARK: Moving between pages

    /// The first page is on screen.
    func begin() {
        dial.isCalm = isCalm
        startGate()
    }

    /// Goes to a page. `direction` is -1 for back.
    func go(_ next: OBPage, direction: CGFloat = 1, flying flyer: OBFlyer? = nil) {
        guard next != page else { return }
        let old = layers.last
        let isSameTone = page.tone == next.tone
        // The clock has to swing up from the headline before its words come.
        let late = next.pose == .big && page.pose != .big ? 0.3 : 0
        let layer = OBLayer(page: next, direction: direction, isSameTone: isSameTone, late: late)
        if next == .demo || next == .video { OBStoneScene.shared.warm() }

        gate?.cancel()
        isPlayingText = false
        recorder = .ready
        isSheetOpen = false
        isStoneReady = false
        hasCommitted = false
        isWaitingForRating = false
        hold.reset()
        finger = nil
        isClockHintShown = next.pose == .big && next == .bed
        anchors = anchors.filter { $0.key == .button }
        page = next
        self.flyer = isCalm ? nil : flyer
        save()

        old?.leave(direction, foot: footHeight, isCovered: !isSameTone)
        if !isSameTone {
            layer.opening = direction > 0 ? 0 : 1
            OBSound.open.play()
        }
        // Going back, the page that leaves stays on top and closes.
        if direction < 0, !isSameTone { layers.insert(layer, at: 0) } else { layers.append(layer) }
        startGate()
        dial.turn(direction)
        dial.pose(for: next, anchors: anchors)
        settle(layer, leaving: old, direction: direction, isSameTone: isSameTone)
    }

    /// Through the keyhole: the first page is put behind the wall, and the
    /// wall stays until the hole is larger than the screen.
    func passWall() {
        guard page == .wall, let wall = layers.last else { return }
        let next = OBLayer(page: .open, direction: 1, isSameTone: true, late: isCalm ? 0.2 : 0.72)
        isPassingWall = true
        page = .open
        save()
        dial.pose(for: .open, anchors: anchors)
        wall.leave(1, foot: footHeight, isHole: !isCalm)
        layers.insert(next, at: 0)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.isCalm == true ? 0.3 : 0.95))
            self?.isPassingWall = false
            try? await Task.sleep(for: .seconds(0.4))
            self?.layers.removeAll { $0.id == wall.id }
        }
    }

    /// Opens or closes the page of the other colour, then drops the old one.
    private func settle(_ layer: OBLayer, leaving old: OBLayer?, direction: CGFloat, isSameTone: Bool) {
        let response = (direction > 0 ? layer.page : old?.page ?? layer.page).opensFromDial ? 0.95 : 0.56
        Task { [weak self] in
            // One frame with the new page in place, so it opens from the start.
            try? await Task.sleep(for: .milliseconds(16))
            guard let self else { return }
            if !isSameTone {
                withAnimation(isCalm ? .easeOut(duration: 0.22) : .ob(response)) {
                    if direction > 0 { layer.opening = 1 } else { old?.opening = 0 }
                }
            }
            try? await Task.sleep(for: .seconds(isSameTone ? 0.45 : response * 1.15))
            layers.removeAll { $0.id == old?.id }
        }
    }

    var back: OBPage? {
        switch page {
        case .chains, .wall, .open, .setup, .done, .offer: nil
        case .solve: .open
        case .name: isPlayingText ? nil : .solve
        case .life: .name
        case .pattern: .life
        case .miss: .pattern
        case .cost: .miss
        case .barrier: answers.pattern == .begin ? .pattern : .cost
        case .why: .barrier
        case .deeper: isPlayingText ? nil : .why
        case .reflect: .deeper
        case .days: .reflect
        case .bed: .days
        case .wake: .bed
        case .train: .wake
        case .sched: .train
        case .apps: .sched
        case .demo: .apps
        case .video: .demo
        case .record: recorder == .recording ? nil : .video
        case .stone: .video
        case .visits: .stone
        case .day: .visits
        case .price: isOverHome ? nil : .day
        }
    }

    func goBack() {
        guard let back else { return }
        OBFeedback.tap()
        go(back, direction: -1)
    }

    /// The corner button for a page that does not have to be answered.
    var canSkip: Bool { page == .deeper && !isPlayingText }

    /// Skipping the reason keeps the one they already picked.
    func skip() {
        guard canSkip else { return }
        OBFeedback.tap()
        if !Self.isReason(answers.reason) { answers.reason = (answers.why ?? .promise).sentence }
        go(.reflect)
    }

    // MARK: The waiting button

    var isGated: Bool { page.wait != nil && !seen.contains(page) }

    /// How long the button of this page waits, shorter with Reduce Motion.
    var gateDuration: Double { (page.wait ?? 0) * (isCalm ? 0.4 : 1) }

    private func startGate() {
        gateStartedAt = nil
        guard isGated else { return }
        gateStartedAt = Date()
        let page = page
        // "Same day" opens its button itself, when its last moment was seen.
        let limit = page == .day ? gateDuration + 6 : gateDuration
        gate = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled else { return }
            self?.ready(page)
        }
    }

    /// The page has said what it has to say.
    func ready(_ done: OBPage) {
        guard !seen.contains(done) else { return }
        withAnimation(.ob(0.35, 0.6)) { _ = seen.insert(done) }
        if done == page {
            gate?.cancel()
            OBFeedback.soft()
        }
    }

    // MARK: Showing how things move, once

    func isTaught(_ key: String) -> Bool { taught.contains(key) }
    func teach(_ key: String) { taught.insert(key) }

    /// Plays a small movement twice, once ever per kind of control, and only
    /// while `isWanted` holds: the first touch ends it.
    func coach(
        _ key: String,
        after first: Double = 1.2,
        every step: Double = 1.05,
        isWanted: @escaping () -> Bool,
        move: @escaping (Int) -> Void
    ) async {
        guard !taught.contains(key) else { return }
        try? await Task.sleep(for: .seconds(first))
        for turn in 0..<2 {
            guard !Task.isCancelled, isWanted() else { return }
            taught.insert(key)
            move(turn)
            try? await Task.sleep(for: .seconds(step))
        }
    }

    // MARK: Helpers

    func place(_ key: OBAnchorKey, _ frame: CGRect) {
        guard anchors[key] != frame else { return }
        anchors[key] = frame
        if key != .button, key != .echo, key != .field, key != .reason {
            dial.pose(for: page, anchors: anchors)
        }
    }

    func send(_ kind: OBSignal.Kind) { signal = OBSignal(kind: kind) }

    func show(_ message: String) {
        toastTask?.cancel()
        withAnimation(.ob(0.4, 0.85)) { toast = message }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.3))
            guard !Task.isCancelled else { return }
            withAnimation(.ob(0.4)) { self?.toast = nil }
        }
    }

    private func save() {
        guard !isOverHome else { return }
        OnboardingDraft(answers: answers, page: page.rawValue, offerEndsAt: offerEndsAt).save(defaults)
    }

    /// The last page is done: the answers become the real plan, and Home opens.
    func finish() {
        if !isOverHome { OnboardingDraft.clear(defaults) }
        onFinish()
    }

    /// The plan is theirs. Whoever is set up already goes straight on.
    func goOnPaid() {
        if isOverHome, !shop.needsSetup { finish() } else { go(.setup) }
    }

    /// No plan today: Home, where every touch brings the price page back.
    func leaveWithoutPlan() {
        guard page == .price || page == .offer else { return }
        offerEndsAt = nil
        if !isOverHome { OnboardingDraft.clear(defaults) }
        onLeave()
    }
}

/// Where the recording page is.
nonisolated enum OBRecorderState: Sendable {
    case ready, recording, review
    /// The camera gives no picture, or could not be opened.
    case problem
    /// The camera is switched off for this app.
    case denied
}

/// The ghost finger.
struct OBFinger: Equatable {
    var point: CGPoint
    var isPressed = false
    /// Darker, for a white page.
    var isOnLight = false
}

/// The second it takes to commit.
@Observable
@MainActor
final class OBHold {
    private(set) var progress: Double = 0
    private(set) var isHolding = false
    @ObservationIgnored private var spring = OBSpringValue(0)
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var onDone: (() -> Void)?

    func press(_ done: @escaping () -> Void) {
        guard !isHolding else { return }
        isHolding = true
        ticks = 0
        progress = 0
        onDone = done
        OBFeedback.soft()
        OBTicker.shared.run(self) { [weak self] dt in self?.fill(dt) ?? false }
    }

    private func fill(_ dt: Double) -> Bool {
        guard isHolding else { return false }
        progress = min(1, progress + dt)
        // Three firmer steps on the way, so the hand feels it is nearly there.
        if Int(progress * 4) > ticks, progress < 1 {
            ticks += 1
            OBFeedback.holdStep(ticks)
        }
        guard progress >= 1 else { return true }
        isHolding = false
        let done = onDone
        onDone = nil
        done?()
        return false
    }

    /// Let go too early: it runs back.
    func release() {
        guard isHolding else { return }
        isHolding = false
        onDone = nil
        settle(to: 0, 0.4)
    }

    /// A small movement by itself, to show that it fills.
    func settle(to value: Double, _ response: Double) {
        guard !isHolding else { return }
        spring.value = progress
        spring.spring(to: value, response: response, damping: 1)
        OBTicker.shared.run(self) { [weak self] dt in
            guard let self, !isHolding else { return false }
            _ = spring.step(dt)
            progress = max(0, spring.value)
            return spring.isMoving
        }
    }

    func reset() {
        OBTicker.shared.stop(self)
        isHolding = false
        onDone = nil
        progress = 0
        spring.set(0)
    }
}
