import CoreLocation
import Foundation
import Observation
import UIKit

/// Which screen the morning flow should be showing.
///
/// Derived from `GymSession.state` rather than stored, so there is exactly one
/// thing to get right and the UI can never disagree with the session.
enum MorningRoute: Equatable {
    case decision
    case mission
    case countdown
    case departed
    case confirmingArrival
    case arrivalTrouble
    case plansChanged
    case quickWorkoutPicker
    case quickWorkoutActive
    /// "finish" was tapped: the finish button counts down the Apple Health check (up to 15 s).
    case homeWorkoutCheck
    /// The photo step: Health had nothing, the photo is the proof (FLOW, Flow 4).
    case homeWorkoutProof
    /// The home workout counted. The screen that was up plays a short beat, then the morning
    /// lands on Home and the done flow plays.
    case homeWorkoutCounted
    case cantToday
    case gymSuccess
}

/// Where the user opened the can't today screen from, so its X can take them back there.
enum CantTodayOrigin: Equatable {
    /// "can't today" on the alarm screen: back to the alarm screen.
    case alarm
    /// "plans changed" on the wake page: back to the wake page ("let's go").
    case wakePage
    /// The X on the trip page, the countdown or the mission: back to that screen.
    case trip
    /// The countdown ran out ("plans changed" with the window closed): back to that screen.
    case closedWindow
}

/// Runs the morning, from the alarm to whatever actually happened.
///
/// The shape of this type follows the product's central claim: **make the
/// decision hard to avoid, then get out of the way.** Up to the point the user
/// says "I'm going" the app is deliberately in their face. After the activation
/// mission it becomes almost entirely passive — geofence, dwell, unlock — and
/// the user should be able to complete a whole gym session without touching
/// GymLock again.
///
/// Three properties are worth calling out.
///
/// **The countdown is a deadline, not a timer.** The session stores an absolute
/// `Date`, and every reading is `deadline - now`. Kill the app, reboot the
/// phone, fly through a timezone: reopening recomputes the truth.
///
/// **Arrival unlocks; a workout does not gate anything.** A user with no watch
/// and no tracker has exactly the same experience as one with both. Requiring
/// `HKWorkout` before returning somebody's apps would punish them for their
/// choice of hardware.
///
/// **Apps always come back.** Every lock carries a deadline, the shield service
/// keeps its own independent ledger, and the failsafe runs on every foreground.
/// There is no path through this class that can leave a phone shielded forever.
@Observable
@MainActor
final class GymSessionCoordinator {
    private enum Key {
        static let session = "gymlock.activeSession"
        /// Slots already resolved today, as `"<slotID>|<yyyy-MM-dd>"`.
        ///
        /// Without this, someone who says "can't today" at 6:35 and reopens the
        /// app at 6:50 has their apps locked again by the clock check. That is
        /// the single worst bug this feature could ship with.
        static let resolvedSlots = "gymlock.alarm.resolvedSlots"
        /// Gym days already offered the skip screen after the phone was off,
        /// as day keys, so each is offered once.
        static let offeredMissedDays = "gymlock.alarm.offeredMissedDays"
        /// When the phone-off check first ran. Days before it are never
        /// offered, so an update never reaches back into old weeks.
        static let missedCheckSince = "gymlock.alarm.missedCheckSince"
        /// The day the workout-done notification was tapped for, until the
        /// Progress spotlight (Step 3) shows it.
        static let spotlightDay = "gymlock.progress.pendingSpotlightDay"
        /// The day the "make it up" screen was last shown. The at-risk
        /// notification stays quiet that day (FLOW, Flow 6).
        static let sawMakeUpDay = "gymlock.streak.sawMakeUpDay"
        /// When the pending at-risk notification is due, so a second one
        /// is never sent the same day (FLOW, Flow 6).
        static let atRiskFireDate = "gymlock.streak.atRiskFireDate"
    }

    /// Coalesces the at-risk and freeze notices after a burst of changes.
    private var streakNoticeTask: Task<Void, Never>?
    /// The pause last pushed to the OS, so alarms are only re-synced when a
    /// planned freeze starts, is refunded, or its week ends.
    private var lastPausedUntil: Date??
    /// What was last handed to the OS for the freeze notices.
    private var freezeNoticeSignature: [FreezeNotice.Planned]?
    /// Set by the Home banner's "reschedule for today", so the skip screen
    /// opens straight on the picker. Not persisted.
    private(set) var wantsReschedulePicker = false

    /// Set while an ignored alarm is being closed, so ending the session
    /// does not cancel the "pick a day" notice it just made sure of.
    private var isEndingIgnoredAlarm = false

    /// The morning in progress, if there is one.
    private(set) var session: GymSession?
    /// Set when the user has left and the confirmation screen has not been seen.
    private(set) var isShowingDepartureMoment = false

    private let defaults: UserDefaults
    private let notifier: MorningNotifier
    private let location: SessionLocationMonitor
    private let alarms: any AlarmScheduling

    let shield: any AppShielding
    let arrival: GymArrivalMonitor
    let health: HealthWorkoutObserver
    /// Every gym visit, from arrival until the workout is done or the visit
    /// closes (FLOW, Flow 3). Outlives the session on purpose.
    let visits: GymVisitTracker
    /// The one app-level photo store, so a camera photo can prove "I'm here".
    private(set) var photos: ProgressPhotoStore?
    /// A tab a notification tap asked for. The tab shell switches and clears it.
    private(set) var requestedTab: RootTab?
    /// The day the Progress spotlight is pending for. The tab shell takes it
    /// once, when it switches to Progress for that tap.
    private(set) var pendingSpotlightDay: Date?

    private var ticker: Task<Void, Never>?
    /// The Apple Health check after "finish" (FLOW, Flow 4). Cancelled when the workout counts.
    private var healthCheckTask: Task<Void, Never>?

    /// The screen the can't today X goes back to. Nil when the screen was opened for a morning
    /// that is already over (the missed-alarm notice, a phone that was off): its X then ends it.
    private var cantTodayReturn: (sessionID: UUID, state: GymSessionState, origin: CantTodayOrigin)?
    /// Where the open can't today screen came from, if it can go back.
    var cantTodayOrigin: CantTodayOrigin? {
        guard let back = cantTodayReturn, back.sessionID == session?.id else { return nil }
        return back.origin
    }
    /// The long-lived observers, held somewhere that can clean itself up.
    private let observers = AlarmObserverBag()
    /// The evening lock. Independent of the session: it holds the shield by
    /// the clock, and only ever inside its own window.
    let windDown = WindDownController()
    /// The sound the user wakes up to, once the app is frontmost.
    let ringer = AlarmRinger()

    /// Injected so the coordinator can read the plan and write outcomes without
    /// owning a second copy of either.
    private weak var store: AppStore?

    /// Collaborators are optional rather than defaulted inline: they are
    /// `@MainActor` types, and a default argument is evaluated in a nonisolated
    /// context where they cannot be constructed.
    init(
        defaults: UserDefaults = .standard,
        notifier: MorningNotifier? = nil,
        location: SessionLocationMonitor? = nil,
        alarms: (any AlarmScheduling)? = nil,
        shield: (any AppShielding)? = nil,
        arrival: GymArrivalMonitor? = nil,
        health: HealthWorkoutObserver? = nil
    ) {
        self.defaults = defaults
        self.notifier = notifier ?? MorningNotifier()
        self.location = location ?? SessionLocationMonitor()
        self.alarms = alarms ?? AlarmSchedulerFactory.make()
        self.shield = shield ?? AppShieldingFactory.make(defaults: defaults)
        self.arrival = arrival ?? GymArrivalMonitor()
        self.health = health ?? HealthWorkoutObserver(defaults: defaults)
        self.visits = GymVisitTracker(defaults: defaults, notifier: self.notifier)
        pendingSpotlightDay = defaults.object(forKey: Key.spotlightDay) as? Date
    }

    /// Hands over the app's photo store and listens for saved photos.
    func attach(photos: ProgressPhotoStore) {
        guard self.photos == nil else { return }
        self.photos = photos
        photos.addSaveObserver { [weak self] _ in self?.evaluateVisits() }
    }

    // MARK: - Wiring

    /// During the onboarding the plan is only the default one. Nobody chose
    /// it, so none of its alarms, locks, screens or notices may happen yet.
    var isSettingUp: Bool { store?.stage == .onboarding }

    /// False while they have no plan, or have one and are not set up yet.
    private(set) var isMembershipOpen = true

    /// Nothing rings, locks or reminds without a plan. A morning that is
    /// already running is finished first, so nobody is left in the middle of
    /// one with locked apps.
    var isPaused: Bool { !isMembershipOpen && !(isSessionLive && session?.isMakeUpOffer != true) }

    func setMembership(isOpen: Bool) {
        guard isOpen != isMembershipOpen else { return }
        isMembershipOpen = isOpen
        guard store != nil, !isSettingUp else { return }
        if isOpen { resumePlan() } else { pausePlan() }
    }

    /// Gives every app back and takes every alarm and notice away. The plan
    /// itself stays exactly as they made it.
    func pausePlan() {
        guard isPaused else { return }
        AlarmHandoff.clear(defaults: defaults)
        ringer.stop()
        arrival.disarm()
        windDown.stop(shield: shield)
        if shield.isShielded { shield.release() }
        shield.stopNightActivities()
        streakNoticeTask?.cancel()
        freezeNoticeSignature = nil
        lastPausedUntil = nil
        Task { [alarms, notifier] in
            await alarms.cancelAll()
            await notifier.cancelWindDownStart()
            await notifier.cancelStreakAtRisk()
            await notifier.replaceFreezeNotices([])
            await notifier.cancelSessionNotifications()
            // They subscribed while this ran.
            if !isPaused { await syncAlarms() }
        }
    }

    /// The plan counts again from now. The days without it are not missed days.
    private func resumePlan() {
        beginPlan()
        armArrivalIfPossible()
        reconcileWindDown()
        store?.refreshStreak()
        Task { await syncAlarms() }
    }

    func attach(to store: AppStore) {
        self.store = store

        shield.refreshAuthorization()
        arrival.refreshAvailability()
        health.refreshAvailability()

        // Before anything else: if a shield outlived its deadline while the app
        // was closed, lift it now.
        enforceShieldFailsafe()

        restore()
        store.onStreakRefreshed = { [weak self] in self?.streakDidRefresh() }
        wireGymEvents()
        armArrivalIfPossible()
        evaluateVisits()
        startHealthObservation()
        observeAlarmFiring()
        observeHandoffNotifications()

        guard !isSettingUp else { return }
        guard !isPaused else {
            pausePlan()
            return
        }
        // A cold launch from an alarm tap has no scene-phase change to wait
        // for: the app is already active by the time this runs.
        resumeSessionIfDue()
        reconcileWindDown()
        openPendingSkipScreenIfNeeded()
        offerMissedGymDayIfNeeded()
        streakDidRefresh()
    }

    /// Only the store, without any of the system wiring `attach(to:)` does.
    /// For tests of the session rules.
    func bindStoreOnly(_ store: AppStore) {
        self.store = store
    }

    // MARK: - At the gym

    /// Region crossings after arrival, and arrivals with no alarm running.
    /// Set once; they outlive every session.
    private func wireGymEvents() {
        arrival.onRegionExit = { [weak self] date in self?.noteGymExit(at: date) }
        arrival.onRegionEntry = { [weak self] date in self?.noteGymEntry(at: date) }
        arrival.onUnscheduledArrival = { [weak self] fromStateCheck in
            self?.recordUnscheduledVisit(fromStateCheck: fromStateCheck)
        }
    }

    /// Settles every open visit against the clock, Health and photos.
    @discardableResult
    func evaluateVisits(now: Date = Date(), extraPhotos: [ProgressPhoto] = []) -> [GymVisit] {
        guard let store else { return [] }
        let counted = visits.evaluate(
            now: now,
            store: store,
            photos: (photos?.photos ?? []) + extraPhotos,
            calendar: .current
        )
        settleHomeWorkoutState(counted: counted)
        return counted
    }

    /// A home workout that just counted closes the flow with the saved screen.
    private func settleHomeWorkoutState(counted: [GymVisit]) {
        guard var current = session, current.state == .homeWorkoutAwaitingProof,
              counted.contains(where: { $0.isHome && $0.sessionID == current.id })
        else { return }
        healthCheckTask?.cancel()
        healthCheckTask = nil
        current.state = .homeWorkoutVerified
        current.healthCheckEndsAt = nil
        session = current
        persist()
        Haptics.commit()
    }

    func noteGymExit(at date: Date, now: Date = Date()) {
        visits.noteExit(at: date, now: now, calendar: .current)
        evaluateVisits(now: now)
    }

    func noteGymEntry(at date: Date, now: Date = Date()) {
        visits.noteEntry(at: date)
        evaluateVisits(now: now)
    }

    /// A gym visit with no alarm running (FLOW, Flow 3 edge cases): the same
    /// dwell check already passed, there is no lock to lift, and the same
    /// workout rules decide whether it counts, on the arrival day. Time at
    /// the gym only counts when the app saw them come in.
    @discardableResult
    func recordUnscheduledVisit(fromStateCheck: Bool, at arrivedAt: Date = Date()) -> GymVisit? {
        guard let store, !isPaused else { return nil }
        if let current = session, current.state.isLive, current.isMakeUpOffer != true { return nil }
        guard visits.openVisit(now: arrivedAt, calendar: .current) == nil else { return nil }

        let day = Calendar.current.startOfDay(for: arrivedAt)
        let outcome = SessionOutcome(date: arrivedAt, kind: .showedUp, countsOn: day, proof: .unproven)
        store.log.record(outcome)
        store.record(.gymArrivalVerified, detail: "no alarm")
        return beginVisit(
            outcomeID: outcome.id,
            sessionID: nil,
            countsOn: day,
            arrivedAt: arrivedAt,
            timeCounts: !fromStateCheck
        )
    }

    /// Starts following a visit: the "you're in" line, the Health check, and
    /// the workout-done notification at 30 minutes (scheduled by `evaluate`).
    @discardableResult
    private func beginVisit(
        outcomeID: UUID,
        sessionID: UUID?,
        countsOn: Date,
        arrivedAt: Date,
        timeCounts: Bool,
        manualAt: Date? = nil,
        evaluateAt: Date? = nil
    ) -> GymVisit {
        // Inside tonight's sleep window: the night lock stays on, and the
        // done line says what it cost (FLOW, the night lock).
        let night = store?.plan.nightLockWindow(at: arrivedAt, calendar: .current)
        let visit = GymVisit(
            outcomeID: outcomeID,
            sessionID: sessionID,
            countsOn: countsOn,
            arrivedAt: arrivedAt,
            timeCounts: timeCounts,
            manualAt: manualAt,
            sleepBedtime: night.map { TimeOfDay(from: $0.start).clockString }
        )
        visits.begin(visit)

        Task { [notifier] in await notifier.sendArrival() }
        fetchWorkouts(around: manualAt ?? arrivedAt)
        evaluateVisits(now: evaluateAt ?? Date())
        return visit
    }

    /// Workouts already in Health for this visit's window.
    private func fetchWorkouts(around anchor: Date) {
        guard health.isUsable else { return }
        let interval = DateInterval(
            start: anchor.addingTimeInterval(-WorkoutRules.healthEarliestBeforeArrival),
            end: anchor.addingTimeInterval(WorkoutRules.healthWindowAfterArrival)
        )
        Task {
            let found = await health.workouts(in: interval)
            visits.add(found, now: Date())
            evaluateVisits()
        }
    }

    /// Home inside the gym area: time only counts once the app saw them leave
    /// home (FLOW, Flow 3 edge cases).
    private func homeIsInsideGym(_ session: GymSession) -> Bool {
        guard session.departedAt == nil,
              let anchor = session.anchor,
              let gym = store?.primaryGym
        else { return false }
        let start = CLLocation(latitude: anchor.latitude, longitude: anchor.longitude)
        return gym.distance(from: start) <= gym.radius
    }

    /// Lands on Progress with the spotlight pending for `day`. Never starts
    /// a session.
    func openProgressSpotlight(for day: Date) {
        let start = Calendar.current.startOfDay(for: day)
        pendingSpotlightDay = start
        defaults.set(start, forKey: Key.spotlightDay)
        // The success screen sits on top of the tabs; it is done anyway.
        if let current = session, current.state.isResolved, current.isMakeUpOffer != true {
            endSession()
        }
        requestedTab = .progress
    }

    func consumeRequestedTab() {
        requestedTab = nil
    }

    /// Reads and clears the pending spotlight. Called once by the tab shell.
    func takePendingSpotlightDay() -> Date? {
        let day = pendingSpotlightDay
        pendingSpotlightDay = nil
        defaults.removeObject(forKey: Key.spotlightDay)
        return day
    }

    /// The second belt on door one.
    ///
    /// The stop intent is the fast path and usually wins. This catches the
    /// cases it cannot see, most importantly a dismissal from the Lock Screen
    /// that never runs an intent at all.
    private func observeAlarmFiring() {
        #if canImport(AlarmKit)
        guard !observers.hasAlarmObserver, #available(iOS 26.0, *),
              let scheduler = alarms as? AlarmKitAlarmScheduler
        else { return }

        observers.hold(alarm: scheduler.observeAlarmUpdates { id in
            // Writing rather than starting directly: this arrives off the main
            // actor, and the handoff's one-shot take is what stops the intent
            // and this observer from starting two sessions for one alarm.
            // `.fired`: the alarm is ringing and nobody has touched it. A
            // Stop or Snooze tap already written is never overwritten.
            AlarmHandoff.write(.init(slotID: id, firedAt: Date(), action: .fired))
            Task { @MainActor [weak self] in self?.resumeSessionIfDue() }
        })
        #endif
    }

    /// An intent running while the app is already frontmost produces no scene
    /// phase change, so the note would sit there until the next backgrounding.
    private func observeHandoffNotifications() {
        guard !observers.hasHandoffObserver else { return }

        observers.hold(handoff: NotificationCenter.default.addObserver(
            forName: .gymLockAlarmHandoffAvailable,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.resumeSessionIfDue() }
        })

        // A non-alarm notification tapped while the app is frontmost.
        observers.hold(route: NotificationCenter.default.addObserver(
            forName: .gymLockNotificationRouteAvailable,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.openPendingSkipScreenIfNeeded() }
        })
    }

    var alarmCapability: AlarmDeliveryCapability { alarms.capability }
    var shieldCapability: ShieldCapability { shield.capability }
    var locationMonitor: SessionLocationMonitor { location }

    /// Called on every foreground.
    ///
    /// Three cheap, idempotent checks that between them recover from anything
    /// that happened while the app was not running.
    func applicationDidBecomeActive() {
        enforceShieldFailsafe()
        // Before the shield is reconciled: an ignored alarm must end, not be
        // locked again.
        endIgnoredSessionIfNeeded()
        resolveElapsedRunningLate()
        reconcileShieldWithSession()
        // A snooze that ran out while the app was backgrounded must resolve the
        // moment the user looks at the phone. Without this, someone who taps
        // "5 more min" and puts the phone down could come back to a screen
        // still promising an alarm that already passed.
        resolveElapsedSnooze()
        guard !isSettingUp, !isPaused else { return }
        // Door three: the user ignored the alarm and simply opened the app.
        resumeSessionIfDue()
        // Door four, in effect: the evening lock catches up with the clock.
        reconcileWindDown()
        evaluateVisits()
        openPendingSkipScreenIfNeeded()
        offerMissedGymDayIfNeeded()
        // A day change or a grant date passing while the app was away.
        store?.refreshStreak()
        Task { await health.fetchNewWorkouts() }
    }

    // MARK: - Starting the morning from outside the app

    /// Starts or resumes the morning when the app comes back to life.
    ///
    /// Three inputs, in priority order: a note left by the alarm's own button, a
    /// note left by a notification response, and, if neither exists, the plain
    /// question of whether the clock is inside a window that should already have
    /// begun.
    func resumeSessionIfDue(at now: Date = Date()) {
        guard let store else { return }
        guard !isPaused else {
            AlarmHandoff.clear(defaults: defaults)
            return
        }

        // A week frozen ahead of time: nothing rings or locks until Monday
        // (FLOW, Flow 5). A stray note from an alarm that rang before the
        // freeze was planned is dropped.
        if let end = store.frozenWeekEnd, now < end {
            if AlarmHandoff.peek(now: now, defaults: defaults) != nil { AlarmHandoff.clear(defaults: defaults) }
            return
        }

        // An open skip screen for a past day never holds up a real alarm.
        let isLive = (session?.state.isLive ?? false) && session?.isMakeUpOffer != true
        // The app's defaults are `.standard`, where the alarm's intents
        // write; tests pass their own suite.
        let pending = AlarmHandoff.peek(now: now, defaults: defaults)
        let resolution = SessionResume.resolve(
            now: now,
            isSessionLive: isLive,
            liveSlotID: isLive ? session?.slotID : nil,
            liveSessionDay: isLive ? session?.day : nil,
            handoff: pending,
            // The enabled slots carry the real ring time (wake time, or the
            // time to go), so the clock check follows the flow.
            slots: store.plan.enabledSlots,
            windowMinutes: store.plan.windowMinutes,
            resolvedKeys: resolvedSlotKeys,
            alarmSlotIDs: store.plan.oneOffSlotIDs
        )

        // Cleared when acted on, and when it is a note for a day already
        // settled or for the morning already running. A note for a different
        // slot during a live session is left to wait.
        if resolution.clearsHandoff {
            AlarmHandoff.clear(defaults: defaults)
        }

        // The morning is already running (the observer got there first, or
        // this is the snooze's second ring) and the user has now tapped the
        // system alarm: the app's ringer goes quiet with it. "I'm up" /
        // "I'm going" is the commitment itself; a snooze is taken.
        switch resolution.acknowledgedAction {
        case .stopped?:
            ringer.stop()
            commitFromSystemAlarm()
        case .snoozed?:
            ringer.stop()
            snooze(at: pending?.firedAt ?? now, sourceAlarmID: pending?.slotID)
        default: break
        }

        guard let decision = resolution.decision else { return }

        // A one-off alarm carries its own id; the plan maps it back to its slot.
        let slot = store.plan.slot(forAlarmID: decision.slotID)
        // The snooze's second ring reaching an app that never saw the first
        // (the phone stayed locked throughout): the same morning, snooze
        // already spent.
        let isSecondRing = SnoozeAlarmID.isSnooze(decision.slotID)

        // `startAt` rather than `now`: the deadline is measured from when the
        // alarm actually rang, so ignoring it for ten minutes does not quietly
        // buy ten more minutes.
        // Stop and Snooze on the system alarm never restart the song, and
        // nothing plays over a system alarm that is still ringing.
        beginSession(
            for: slot,
            at: decision.startAt,
            startsRinger: decision.mayStartRinger && !isSecondRing
        )
        if isSecondRing { markSnoozeSpentBySecondRing(at: decision.startAt) }

        switch decision.action {
        case .stopped?:
            // "I'm up" / "I'm going" on the system alarm: straight on to the
            // quick task or the countdown. No second "I'm up" in the app.
            commitFromSystemAlarm()
        case .snoozed?:
            snooze(at: decision.startAt, sourceAlarmID: decision.slotID)
        default:
            break
        }
    }

    /// The system alarm's stop button, honoured as the commitment.
    ///
    /// Idempotent: only a session still waiting for its answer commits, so
    /// the intent and the observer racing, a relaunch, or a stale note can
    /// never commit twice or rewind a morning already under way.
    private func commitFromSystemAlarm() {
        guard let current = session,
              current.isMakeUpOffer != true,
              !current.state.hasCommitted,
              Self.awaitsAnswer(current.state)
        else { return }
        commitToGoing()
    }

    /// The states in which the alarm is still waiting for "I'm up".
    static func awaitsAnswer(_ state: GymSessionState) -> Bool {
        switch state {
        case .alarmFired, .awaitingDecision, .snoozed, .runningLate: true
        default: false
        }
    }

    /// A session begun from the snooze's second ring: the one snooze is
    /// already spent, and the system alarm is the one ringing.
    private func markSnoozeSpentBySecondRing(at date: Date) {
        guard var current = session, current.snoozeUsedAt == nil,
              Self.awaitsAnswer(current.state)
        else { return }
        current.snoozeUsedAt = date
        current.snoozeExpiresAt = nil
        current.snoozeRealert = .systemAlarm
        session = current
        persist()
    }

    // MARK: - Wind-down

    /// Brings the evening lock in line with the clock and its notification
    /// with the plan.
    ///
    /// Called on attach and on every foreground, and after any edit to the
    /// wind-down window, because a user setting the window at 11:15 while
    /// standing inside it should see the lock go on without a relaunch.
    func reconcileWindDown(now: Date = Date()) {
        // During the onboarding there is no bedtime yet, only a default one.
        // Nothing may lock on it, and its notification would ask for
        // permission before anyone said what it is for.
        guard let store, store.stage != .onboarding else { return }
        guard !isPaused else {
            windDown.stop(shield: shield)
            return
        }
        // A bedtime changed yesterday takes over once last night is done.
        store.applyDuePendingBedtime(now: now)
        shield.syncNightActivities(plan: store.plan, now: now)
        windDown.reconcile(now: now, plan: store.plan, shield: shield)
        syncWindDownNotification(plan: store.plan, now: now)
    }

    /// One heads-up at the window's start, cancelled the moment the lock is
    /// off. It exists because the lock engages on the next run of the app, and
    /// the notification is what gives the evening a next run.
    private func syncWindDownNotification(plan: MorningPlan, now: Date) {
        let notifier = self.notifier

        // Only a night ending on a sleep-schedule day (the day you wake), so
        // it starts the evening before an overnight wake day. Tonight keeps its bedtime even when a new one is
        // pending, so the heads-up fires when tonight's lock really starts.
        let start = plan.nextNightLockStart(after: now, calendar: .current)
        Task {
            if let start {
                await notifier.scheduleWindDownStart(at: start)
            } else {
                await notifier.cancelWindDownStart()
            }
        }
    }

    // MARK: - Resolved slots

    private var resolvedSlotKeys: Set<String> {
        Set(defaults.stringArray(forKey: Key.resolvedSlots) ?? [])
    }

    /// Remembers that this slot is finished for the session's own day.
    ///
    /// Keyed by the day the alarm rang, so a session from yesterday closed
    /// this morning can never suppress today's alarm. Only today's and
    /// yesterday's keys are kept, so the list cannot grow without bound.
    private func markSlotResolved(_ session: GymSession, at now: Date = Date()) {
        let calendar = Calendar.current
        let key = SessionResume.resolvedKey(slotID: session.slotID, day: session.day)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let recent = [now, yesterday].map { SessionResume.dayKey(for: $0) }

        var kept = resolvedSlotKeys.filter { stored in recent.contains { stored.hasSuffix("|\($0)") } }
        kept.insert(key)
        defaults.set(Array(kept), forKey: Key.resolvedSlots)
    }

    // MARK: - Derived

    var isSessionLive: Bool { session?.state.isLive ?? false }

    /// The screen the flow should present.
    var route: MorningRoute? {
        guard let session, session.state.isLive else { return nil }

        switch session.state {
        // A running snooze stays on the decision screen. The screen itself
        // knows it is counting down, which keeps the five minutes and the
        // decision in one place rather than inventing a screen the user has to
        // be moved off again.
        case .alarmFired, .awaitingDecision, .snoozed, .runningLate:
            return .decision
        case .activationMission:
            return .mission
        case .preparing:
            return isShowingDepartureMoment ? .departed : .countdown
        case .departed:
            return isShowingDepartureMoment ? .departed : .countdown
        case .approachingGym:
            return .confirmingArrival
        case .arrived:
            return .gymSuccess
        case .arrivalTrouble:
            return .arrivalTrouble
        case .windowExpired:
            return .plansChanged
        case .quickWorkoutOffered:
            return .quickWorkoutPicker
        case .quickWorkoutActive:
            return .quickWorkoutActive
        case .homeWorkoutAwaitingProof:
            return session.healthCheckEndsAt != nil ? .homeWorkoutCheck : .homeWorkoutProof
        case .homeWorkoutVerified:
            return .homeWorkoutCounted
        case .cantToday:
            return .cantToday
        default:
            return nil
        }
    }

    var hasExpiredUnresolved: Bool {
        session?.state == .windowExpired
    }

    // MARK: - Shield

    /// Applies the shield for the active session.
    ///
    /// Called at the start of a morning and re-asserted on foreground. Safe to
    /// call repeatedly: the shield service overwrites rather than stacks.
    private func applyShield(for session: GymSession) {
        guard shield.hasSelection else { return }

        // Before a commitment the lock lifts at the session's own deadline
        // (alarm + window + 90 min, max 4 h), which running late moves.
        let deadline = session.state.hasCommitted
            ? ShieldPolicy.deadline(forWindowMinutes: session.windowMinutes)
            : session.effectiveLockDeadline

        // The handover. If the wind-down lock currently owns the shield, this
        // call takes ownership in one step: the shield is re-applied with the
        // session's own deadline and the owner flips to `.gymSession` with no
        // release in between, so there is never a second where the blocked
        // apps are free between the night and the morning.
        shield.apply(until: deadline, sessionID: session.id, owner: .gymSession)

        if var updated = self.session {
            updated.shieldFailsafeDeadline = deadline
            self.session = updated
            persist()
        }

        store?.record(.shieldApplied, sessionID: session.id)
    }

    /// Lifts the shield because the user earned it or resolved the day.
    ///
    /// Only the gym session's own shield answers to the session. A wind-down
    /// shield belongs to the night and is released by the clock, never by
    /// something the morning did.
    private func releaseShield(sessionID: UUID?) {
        guard shield.isShielded else { return }
        guard shield.owner == .gymSession || shield.owner == nil else { return }
        shield.release()
        store?.record(.shieldRemoved, sessionID: sessionID)
    }

    /// The hard safety net.
    ///
    /// Runs on launch and on every foreground. If a lock has outlived its
    /// deadline for any reason — a crash, corrupted state, a callback that never
    /// arrived — the apps come back and the release is recorded as technical.
    /// No gym visit is credited, and nothing punishes the user for it.
    private func enforceShieldFailsafe() {
        guard shield.enforceFailsafe(now: Date()) else { return }

        store?.record(.technicalRelease, detail: "failsafe deadline reached")

        guard var current = session else { return }
        current.wasTechnicallyReleased = true
        session = current
        persist()
    }

    /// Makes the shield match the session after time has passed unobserved.
    ///
    /// Both directions matter. A morning that started while the app was closed
    /// needs its shield applied; a session that ended needs it gone.
    private func reconcileShieldWithSession() {
        guard let current = session, current.state.isLive else {
            if shield.isShielded {
                if shield.owner == .windDown {
                    // The night lock answers for itself, against its own
                    // window, not against the session.
                    reconcileWindDown()
                } else {
                    releaseShield(sessionID: nil)
                }
            }
            return
        }

        if current.state.wantsShield, !current.homeWorkoutMinimumReached(at: Date()) {
            if !shield.isShielded { applyShield(for: current) }
        } else if shield.isShielded {
            releaseShield(sessionID: current.id)
        }
    }

    // MARK: - Scheduling alarms

    /// Pushes the current plan to the OS.
    ///
    /// A whole-set replace, so editing a slot cannot leave the old alarm behind
    /// and re-running this on every launch converges rather than accumulating.
    func syncAlarms() async {
        guard let store else { return }
        guard !isPaused else {
            await alarms.cancelAll()
            return
        }
        let plan = store.plan
        let profile = store.profile

        let soundFile = notificationSoundFileName(for: profile)
        // Which alarms ring is decided in one pure place (`AlarmPlan`): the
        // gym alarm or the time to go, the plain wake alarm, and every
        // one-off. The alert is built by the system long before the app runs,
        // so whether it snoozes travels with the request.
        let pausedUntil = store.frozenWeekEnd
        lastPausedUntil = .some(pausedUntil)
        let requests = AlarmPlan.alarms(
            for: plan,
            now: Date(),
            calendar: .current,
            pausedUntil: pausedUntil
        ).map { alarm in
            GymAlarmRequest(
                slotID: alarm.id,
                time: alarm.time,
                weekdays: alarm.weekdays,
                title: Self.alarmTitle(for: alarm.kind),
                message: Self.alarmMessage(for: alarm.kind),
                soundResource: profile.alarmSound.resourceName,
                // The notification backend needs the caf, not the mp3: the
                // system sound facility cannot decode mp3 and silently plays
                // its own default instead.
                soundFileName: soundFile,
                allowsSnooze: alarm.allowsSnooze,
                snoozeMinutes: plan.snoozeMinutes,
                fireDate: alarm.fireDate,
                kind: alarm.kind
            )
        }

        // The notification's snooze button carries the chosen length, so its
        // label is re-registered whenever the plan is pushed to the OS.
        AlarmNotificationDelegate.registerCategories(
            snoozeMinutes: plan.snoozeMinutes,
            snoozeEnabled: plan.snoozeEnabled
        )

        // What the system alarm's snooze button needs to book the second
        // ring by itself, before the app is on screen.
        SnoozeRealertTemplate(
            minutes: plan.snoozeMinutes,
            title: Self.alarmTitle(for: .gym),
            message: Self.alarmMessage(for: .gym),
            soundResource: profile.alarmSound.resourceName,
            soundFileName: soundFile
        ).save()

        await alarms.replaceAll(with: requests)
        // The plan ended while the alarms were being set.
        if isPaused { await alarms.cancelAll() }
    }

    private static func alarmTitle(for kind: AlarmKind) -> String {
        switch kind {
        case .gym: "Gym time"
        case .timeToGo: "Time to go"
        case .plainWake: "Wake up"
        }
    }

    private static func alarmMessage(for kind: AlarmKind) -> String {
        switch kind {
        case .gym, .timeToGo: "You planned this."
        case .plainWake: "Good morning."
        }
    }

    /// Drops one-off alarms once their day is over, so the weekly alarm for
    /// that day comes back on the next sync.
    func expireNextAlarmOverrideIfNeeded(now: Date = Date()) {
        guard let store else { return }
        let kept = store.plan.oneOffAlarms.filter { $0.isActive(at: now) }
        guard kept.count != store.plan.oneOffAlarms.count else { return }
        store.plan.oneOffAlarms = kept
        Task { await syncAlarms() }
    }

    /// Which file a notification should name, following the same fallback
    /// chain the ringer uses so both agree on what "your alarm sound" means.
    private func notificationSoundFileName(for profile: OnboardingProfile) -> String? {
        if profile.alarmSound == .ownSong {
            // The trimmer exports a caf sibling into Library/Sounds precisely
            // so the notification has something legal to play.
            if let custom = profile.customAlarmSoundFile {
                let caf = (custom as NSString).deletingPathExtension + ".caf"
                if AlarmTrackResolver.customSongExists(named: caf) { return caf }
            }
            return (profile.previousBundledSound ?? AlarmTrackResolver.guaranteed)
                .notificationFileName
        }
        return profile.alarmSound.notificationFileName
    }

    func alarmAuthorization() async -> AlarmAuthorization {
        await alarms.authorizationStatus()
    }

    @discardableResult
    func requestAlarmAuthorization() async -> AlarmAuthorization {
        await alarms.requestAuthorization()
    }

    // MARK: - Arrival wiring

    /// Registers the gym geofence.
    ///
    /// Armed permanently rather than per session: region monitoring survives
    /// termination and reboot, and that persistence is exactly what lets arrival
    /// be noticed without the user opening anything.
    func armArrivalIfPossible() {
        guard !isPaused, let gym = store?.primaryGym else { return }
        arrival.refreshAvailability()
        guard arrival.canDetectArrival else { return }
        arrival.arm(for: gym)
    }

    /// A gym was saved, or location was allowed, while a session was already on its way. The
    /// watch that starts with the countdown found no gym (or no permission) then, so it starts now.
    func watchForGymMidSession() {
        guard let state = session?.state, state == .preparing || state == .departed else { return }
        beginWatchingForArrival()
    }

    private func beginWatchingForArrival() {
        guard let gym = store?.primaryGym, arrival.canDetectArrival else { return }

        arrival.beginWatching(
            gym: gym,
            onCandidate: { [weak self] in
                Task { @MainActor in self?.noteArrivalCandidate() }
            },
            onArrival: { [weak self] in
                Task { @MainActor in self?.confirmArrival() }
            },
            onTrouble: { [weak self] _ in
                Task { @MainActor in self?.reportArrivalTrouble() }
            }
        )
    }

    /// The phone entered the gym region. Not success yet.
    private func noteArrivalCandidate() {
        guard var current = session, current.state.isLive else { return }
        guard current.arrivalCandidateAt == nil else { return }
        guard current.state == .preparing || current.state == .departed else { return }

        current.arrivalCandidateAt = Date()
        current.state = .approachingGym
        session = current
        persist()

        store?.record(.gymArrivalCandidate, sessionID: current.id)
    }

    /// Arrived. The apps come back without the user touching anything.
    ///
    /// Arriving is a gym visit, not the workout: the day counts once the
    /// workout is done (FLOW, Flow 3), which the visit tracker settles. The
    /// arrival is recorded now as a visit that does not count yet.
    ///
    /// `manual` is the gym photo on the trip page (it replaced "I'm here", Rishi 2026-11-30):
    /// time at the gym can't be measured, so only Apple Health or a camera photo taken after it
    /// can count the day.
    func confirmArrival(manual: Bool = false, at now: Date = Date()) {
        guard var current = session, current.state.isLive else { return }
        guard !current.gymArrivalVerified else { return }

        let timeCounts = !manual && !homeIsInsideGym(current)
        current.arrivedAt = now
        current.gymArrivalVerified = true
        current.hadArrivalTrouble = false
        current.state = .arrived
        session = current

        let outcome = SessionOutcome(
            date: now, kind: .showedUp, sessionID: current.id, countsOn: current.day, proof: .unproven
        )
        store?.log.record(outcome)
        store?.record(.gymArrivalVerified, sessionID: current.id, detail: manual ? "gym photo" : nil)

        releaseShield(sessionID: current.id)
        // A visit never lifts a night lock: if tonight's window is open, it
        // takes the shield straight back (FLOW, the night lock).
        reconcileWindDown(now: now)
        location.endSession()

        Haptics.commit()
        persist()

        Task { [notifier] in await notifier.cancelDeadlineReminder() }

        beginVisit(
            outcomeID: outcome.id,
            sessionID: current.id,
            countsOn: current.day,
            arrivedAt: now,
            timeCounts: timeCounts,
            manualAt: manual ? now : nil
        )
    }

    /// Detection failed for technical reasons.
    ///
    /// Deliberately its own state, and deliberately never recorded as a missed
    /// workout. The user may well be standing in their gym; the phone simply
    /// could not prove it.
    private func reportArrivalTrouble() {
        guard var current = session, current.state.isLive else { return }
        // .preparing too: "i'm at the gym" can be tapped before leaving home was detected.
        let allowed: [GymSessionState] = [.approachingGym, .departed, .preparing]
        guard allowed.contains(current.state) else { return }

        current.hadArrivalTrouble = true
        current.state = .arrivalTrouble
        session = current
        persist()

        store?.record(.technicalFailure, sessionID: current.id, detail: "arrival not confirmed")
    }

    /// Moves a confirming arrival straight to trouble, without waiting out the timeout.
    /// Only the debug simulator uses it: its button went with the old confirming screen.
    func reportArrivalTroubleManually() {
        guard var current = session, current.state == .approachingGym else { return }
        current.hadArrivalTrouble = true
        current.state = .arrivalTrouble
        session = current
        persist()
        store?.record(.technicalFailure, sessionID: current.id, detail: "user asked for help")
    }

    /// A gym photo on the trip page passed the on-device check after GPS stayed too weak to
    /// confirm (Rishi, 2026-11-30: it replaces the old trouble screen and its "I'm here").
    ///
    /// Someone locked out of their apps while standing in their gym must have a way forward
    /// that does not depend on satellite reception. The phone already saw them enter the gym
    /// area, so a photo with gym gear in it is the proof.
    ///
    /// Also reachable from the trip page's "can't see you yet" popup and after "i'm at the gym"
    /// (Rishi, 2026-12-03), so any state of the trip can end here. A photo that passed while iOS
    /// saw the gym area becomes a saved fingerprint of the user's gym (`GymPhotoReference`).
    func confirmArrivalByPhoto(imageData: Data? = nil) {
        guard let current = session, current.state.isLive, !current.gymArrivalVerified else { return }
        let allowed: [GymSessionState] = [.preparing, .departed, .approachingGym, .arrivalTrouble]
        guard allowed.contains(current.state) else { return }
        if arrival.sawGymArea, let imageData, let gymID = store?.primaryGym?.id {
            Task { await GymPhotoReference.save(imageData: imageData, gymID: gymID) }
        }
        // First, so the monitor's own callback finds the arrival already made.
        confirmArrival(manual: true)
        arrival.acceptPhotoConfirmation()
    }

    /// How this morning's gym photo is checked (Rishi, 2026-12-01 / 2026-12-03).
    enum GymPhotoCheck: Equatable {
        /// Any gym gear passes: iOS saw the gym area, or no gym photo is saved yet (there is
        /// always a manual way in).
        case gear
        /// The photo must match the user's saved gym photo: the gym area was never seen.
        case matchGym(UUID)
    }

    var gymPhotoCheck: GymPhotoCheck {
        #if DEBUG
        if let saved = TripSimulation.shared.gpsCase?.savedGymPhoto {
            return saved ? .matchGym(store?.primaryGym?.id ?? UUID()) : .gear
        }
        #endif
        if arrival.sawGymArea { return .gear }
        if let gymID = store?.primaryGym?.id, GymPhotoReference.hasReference(gymID: gymID) {
            return .matchGym(gymID)
        }
        return .gear
    }

    /// "i'm at the gym" on the trip page (Rishi, 2026-12-03). One fresh fix decides, with no
    /// 2-minute check: inside the gym area confirms the arrival at once; far away changes
    /// nothing; no fix (weak signal or location off) leaves the session as it is, and the trip
    /// page offers a closable photo popup.
    func manualCheckIn() async -> GymArrivalMonitor.ManualCheck {
        guard let current = session, current.state.isLive, !current.gymArrivalVerified else { return .confirmed }
        #if DEBUG
        if let faked = TripSimulation.shared.gpsCase?.manual {
            // A GPS-case test: the fix is faked, the rest is the real path.
            try? await Task.sleep(for: .seconds(1.5))
            applyManualCheck(faked)
            return faked
        }
        #endif
        guard let gym = store?.primaryGym else {
            applyManualCheck(.noFix)
            return .noFix
        }
        let fix = await arrival.freshFix()
        // The morning may have moved on while waiting (an arrival, the session ended).
        guard let now = session, now.state.isLive, !now.gymArrivalVerified else { return .confirmed }

        let result: GymArrivalMonitor.ManualCheck
        if let fix {
            let centre = CLLocation(latitude: gym.latitude, longitude: gym.longitude)
            let distance = fix.distance(from: centre)
            result = distance <= gym.radius + ArrivalTuning.dwellTolerance ? .confirmed : .far(distance)
        } else {
            result = .noFix
        }
        applyManualCheck(result)
        return result
    }

    private func applyManualCheck(_ result: GymArrivalMonitor.ManualCheck) {
        switch result {
        case .confirmed:
            // A real GPS fix inside the gym area: time at the gym counts as for any arrival.
            confirmArrival()
            arrival.acceptPhotoConfirmation()
        case .noFix, .far:
            // Nothing changes until a photo passes: the trip page offers a closable photo
            // popup, so a mistaken tap leaves the morning as it was (Rishi, 2026-12-03).
            break
        }
    }

    /// Gives up on confirming and releases the apps without crediting a visit.
    func releaseAfterArrivalTrouble() {
        guard let current = session else { return }

        releaseShield(sessionID: current.id)
        store?.log.record(
            SessionOutcome(date: Date(), kind: .technicalFailure, sessionID: current.id, countsOn: current.day)
        )
        store?.record(.technicalRelease, sessionID: current.id, detail: "user released")

        var updated = current
        updated.wasTechnicallyReleased = true
        session = updated
        persist()

        endSession(clearingAnchor: true)
    }

    /// Retries confirmation from the trouble screen.
    func retryArrival() {
        guard var current = session else { return }
        current.state = .departed
        current.arrivalCandidateAt = nil
        current.hadArrivalTrouble = false
        session = current
        persist()

        beginWatchingForArrival()
    }

    // MARK: - Health

    private func startHealthObservation() {
        guard health.isUsable else { return }

        health.startObserving { [weak self] workout in
            Task { @MainActor in self?.attach(workout) }
        }
    }

    func requestHealthAuthorization() async {
        _ = await health.requestAuthorization()
        startHealthObservation()
        await matchWorkoutForCurrentSession()
    }

    /// Attaches a newly seen workout to whichever session it belongs to.
    ///
    /// A workout is written when it *ends*, so this routinely runs an hour or
    /// more after the user arrived. It never creates a session — it only enriches
    /// one that already exists.
    private func attach(_ workout: DetectedWorkout) {
        guard let store else { return }

        // A gym visit decides for itself whether this proves the workout.
        visits.add([workout], now: Date())
        evaluateVisits()

        // The live session first, then today's completed one. Nothing older is
        // considered: a workout from three days ago is not evidence about today.
        if var current = session,
           let window = current.workoutMatchWindow,
           window.contains(workout.startedAt) || window.contains(workout.endedAt) {
            guard !current.workoutDetected else { return }
            // At the gym, only a workout that proves it is shown as detected.
            if let arrivedAt = current.arrivedAt,
               !WorkoutRules.healthQualifies(workout, arrivedAt: arrivedAt) { return }

            current.workoutDetected = true
            current.detectedWorkout = workout
            session = current
            persist()

            store.log.attachWorkout(toSession: current.id)
            store.record(.workoutDetected, sessionID: current.id, detail: workout.summary)
            return
        }

        // A session that already closed this morning.
        // Found by when it was written, not the day it counts on: a visit
        // after midnight still belongs to the workout that follows it.
        // Gym visits were settled above; this is for home workouts.
        guard let todays = store.log.outcome(recordedOn: workout.startedAt),
              todays.kind != .showedUp,
              !todays.workoutDetected,
              let sessionID = todays.sessionID
        else { return }

        store.log.attachWorkout(toSession: sessionID)
        store.record(.workoutDetected, sessionID: sessionID, detail: workout.summary)
    }

    /// Looks for a workout matching the live session, on demand.
    private func matchWorkoutForCurrentSession() async {
        guard health.isUsable,
              let current = session,
              let window = current.workoutMatchWindow,
              !current.workoutDetected
        else { return }

        let found = await health.workouts(in: window)
        guard let first = found.first else { return }
        attach(first)
    }

    // MARK: - Starting a morning

    /// Called when an alarm fires, or when the user opens the app during a
    /// window that has already begun.
    func beginSession(for slot: AlarmSlot?, at date: Date = Date(), startsRinger: Bool = true) {
        guard let store, !isPaused else { return }

        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)

        if let existing = session, existing.state.isLive {
            if existing.isMakeUpOffer == true {
                // An open skip screen gives way to a real alarm.
                endSession(clearingAnchor: true, keepingReminders: true)
            } else if !calendar.isDate(existing.day, inSameDayAs: date) {
                // A session left over from an earlier day must not block this
                // one: ignored, it ends as missed; otherwise it is dropped.
                endLeftover(existing, now: date)
            } else if existing.slotID == slot?.id {
                // Two sessions in one day are legitimate, but the *same*
                // session reopening is not a new one.
                return
            }
        }

        let plan = store.plan
        // The rhythm for *this* day: a one-off change if the user made one
        // for today, the weekly schedule otherwise.
        let rhythm = plan.rhythm(at: date, calendar: calendar)
        let oneOff = plan.oneOffAlarms.first {
            $0.kind.replacesWeeklyRing && $0.slotID == slot?.id && calendar.isDate(date, inSameDayAs: $0.fireDate)
        }
        let alarmTime = oneOff.map { TimeOfDay(from: $0.fireDate) } ?? slot?.alarmTime ?? rhythm.lockAlarmTime
        let daypart = SessionDaypart(alarmTime)

        var new = GymSession(
            day: day,
            slotID: slot?.id,
            alarmTime: alarmTime,
            isMorningSession: daypart.usesSleepRhythm,
            timeToGymMinutes: rhythm.windowMinutes,
            arrivalTarget: GymSession.arrivalTarget(
                alarmTime: alarmTime,
                near: date,
                timeToGymMinutes: rhythm.windowMinutes,
                calendar: calendar
            ),
            state: .alarmFired
        )
        new.alarmFiredAt = date
        new.snoozeOffered = plan.snoozeEnabled
        new.snoozeLengthMinutes = plan.snoozeMinutes
        // Step 0, by the rhythm in force today. Decides snooze or running late.
        new.flowMode = rhythm.flowMode
        new.lockDeadline = ShieldPolicy.deadline(forWindowMinutes: new.windowMinutes, from: date)

        session = new
        store.record(.alarmFired, sessionID: new.id)

        // Scheduled now, for when the lock lifts, so it arrives even if the
        // app is killed. Committing or resolving cancels it.
        scheduleMissedNotice(for: new)

        // The shield goes on here, not after "I'm going". The product exists
        // precisely for the moment another app wins the argument, and that
        // moment is the thirty seconds after the alarm.
        applyShield(for: new)

        // The chosen track, only while the alarm is still unanswered and the
        // app is already in front. After Stop or Snooze it stays silent.
        if startsRinger {
            startRingingIfFrontmost()
        }

        persist()
        startTicking()
    }

    /// Plays the user's own track, but only with a screen in front of them.
    ///
    /// On iOS 26.1+ AlarmKit itself plays the clip while locked or closed; this
    /// only covers an alarm that fires with the app already open. Starting it
    /// from a background launch would burn battery playing to nobody.
    private func startRingingIfFrontmost() {
        guard let store else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        ringer.haptic = store.plan.alarmHaptic
        ringer.start(for: store.profile)
    }

    /// Lets a user who woke up before the alarm start anyway.
    func startEarly() {
        guard let store else { return }
        let next = store.plan.nextOccurrence()
        beginSession(for: next?.slot)
    }

    /// Whether "start early" is worth offering.
    var canStartEarly: Bool {
        guard session == nil, let store else { return false }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard let today = Weekday(rawValue: weekday) else { return false }
        return store.plan.enabledSlots.contains { $0.days.contains(today) }
    }

    // MARK: - The decision

    /// "I'm going."
    ///
    /// The alarm stops escalating here. The shield is already on and stays
    /// exactly as it is — tapping this must not make the phone *more* punishing,
    /// because the user just did the thing the app wanted.
    func commitToGoing() {
        guard var current = session else { return }

        // The user is up and has decided. Nothing about this moment should
        // still be shouting at them.
        ringer.stop()

        current.committedAt = Date()
        current.snoozeExpiresAt = nil
        current.runningLateUntil = nil
        current.state = .activationMission

        // A snooze re-fire arriving after the user is already up would be the
        // app waking someone who is standing in their kitchen.
        let day = current.day
        Task { [notifier] in
            await notifier.cancelSnoozeRefire()
            await notifier.cancelMissedNotice(day: day)
        }
        clearRunningLateAlarm(for: current)
        clearSnoozeRealert()

        // A temporary anchor, captured now and deleted when the session ends.
        // Never labelled or stored as a home address.
        if let anchor = location.beginSession(onDeparture: { [weak self] in
            Task { @MainActor in self?.markDeparted(detected: true) }
        }) {
            current.anchor = anchor
        }

        session = current
        store?.record(.committed, sessionID: current.id)

        if store?.plan.missionsEnabled == true {
            assignMission()
        } else {
            beginPreparation()
        }

        persist()
        startTicking()
    }

    // MARK: - Snooze

    /// The one snooze.
    ///
    /// Deliberately not a general-purpose delay. The apps stay locked, the
    /// session stays live, and the button is not offered again for the rest of
    /// this session — `snoozeUsedAt` being set is the whole rule, so there is
    /// no counter to display and nobody gets told off for using it once.
    ///
    /// Morning only: someone whose alarm rings after work is already awake, and
    /// a snooze there would be a procrastination button at exactly the moment
    /// the product exists to remove procrastination.
    ///
    /// - Parameters:
    ///   - now: When the snooze was taken. The system alarm's button passes
    ///     the moment of the tap, so the second ring lands where the intent
    ///     already booked it even if the app only catches up later.
    ///   - sourceAlarmID: The alarm that was snoozed, which the re-alert's id
    ///     is derived from. The session's slot when snoozed in the app.
    func snooze(at now: Date = Date(), sourceAlarmID: UUID? = nil) {
        guard var current = session else { return }
        guard SessionVoice(session: current).allowsSnooze else { return }
        guard current.state == .alarmFired || current.state == .awaitingDecision else { return }

        // Silence now, and ring again when the snooze runs out.
        ringer.stop()

        current.snoozeUsedAt = now
        let expiresAt = now.addingTimeInterval(Double(current.snoozeDurationMinutes) * 60)
        current.snoozeExpiresAt = expiresAt
        current.state = .snoozed
        session = current

        store?.record(.snoozed, sessionID: current.id)
        Haptics.soft()
        persist()

        // The ticker resolves the screen while the app is open. The second
        // ring itself is a real one-off system alarm (FLOW, Flow 1: "rings
        // again. apps still locked. no more snooze."); the notification is
        // only the degraded fallback when that cannot be booked.
        startTicking()
        let source = sourceAlarmID.flatMap { SnoozeAlarmID.isSnooze($0) ? nil : $0 }
            ?? current.slotID ?? current.id
        bookSnoozeRealert(for: current, sourceAlarmID: source, at: expiresAt)
    }

    /// Books the snooze's second ring and records how it will be delivered.
    private func bookSnoozeRealert(for snoozed: GymSession, sourceAlarmID: UUID, at fireDate: Date) {
        let sessionID = snoozed.id
        let minutes = snoozed.snoozeDurationMinutes
        let alarmID = SnoozeAlarmID.derive(from: sourceAlarmID)

        // Only on the system alarm backend, and never past the lock deadline
        // (the session would already be over).
        let canUseSystemAlarm = alarms.capability == .systemAlarm
            && snoozed.slotID != nil
            && fireDate < snoozed.effectiveLockDeadline
        if canUseSystemAlarm, let store {
            store.plan.oneOffAlarms.removeAll { $0.kind == .snooze }
            store.plan.oneOffAlarms.append(
                OneOffAlarm(id: alarmID, kind: .snooze, slotID: snoozed.slotID, fireDate: fireDate)
            )
        }

        Task { [weak self, notifier, alarms] in
            var delivery: SnoozeRealertDelivery = .notificationFallback
            if canUseSystemAlarm {
                await self?.syncAlarms()
                if await alarms.scheduledSlotIDs().contains(alarmID) {
                    delivery = .systemAlarm
                }
            }

            guard let self, var current = self.session, current.id == sessionID else { return }
            current.snoozeRealert = delivery
            self.session = current
            self.persist()

            if delivery == .systemAlarm {
                // No second, competing wake-up on top of the system alarm.
                await notifier.cancelSnoozeRefire()
            } else {
                // Degraded: the system alarm could not be booked. Taken back
                // off the plan so nothing half-booked lingers, and the
                // time-sensitive notification stands in.
                if canUseSystemAlarm {
                    self.store?.plan.oneOffAlarms.removeAll { $0.kind == .snooze }
                }
                await notifier.scheduleSnoozeRefire(at: fireDate, minutes: minutes)
            }
        }
    }

    /// Takes the snooze's second ring back off once the morning has its
    /// answer, so a committed, skipped or ended morning never rings again.
    private func clearSnoozeRealert() {
        guard let store, store.plan.oneOffAlarms.contains(where: { $0.kind == .snooze }) else { return }
        store.plan.oneOffAlarms.removeAll { $0.kind == .snooze }
        Task { await syncAlarms() }
    }

    /// Whether the system alarm owns the second ring, in which case the app
    /// plays nothing over it.
    private func systemAlarmOwnsSecondRing(_ session: GymSession) -> Bool {
        session.snoozeRealert == .systemAlarm && alarms.capability == .systemAlarm
    }

    /// Brings the alarm back after the snooze has run out.
    ///
    /// Idempotent: a re-fire that arrives after the user already resolved the
    /// day is dropped, because `state` is no longer `.snoozed`.
    func resolveElapsedSnooze(at now: Date = Date()) {
        guard var current = session, current.snoozeHasElapsed(at: now) else { return }

        current.state = .awaitingDecision
        current.snoozeExpiresAt = nil
        session = current
        persist()

        // The system alarm is ringing the second time itself: no custom
        // audio or haptics over it. Its "I'm up" commits like the first.
        guard !systemAlarmOwnsSecondRing(current) else { return }

        // The shield never came off, so there is nothing to re-apply — only the
        // decision to put back in front of the user.
        Haptics.medium()

        // Degraded fallback: the notification stood in, so the app's own
        // ringer is the alarm when it is in front.
        startRingingIfFrontmost()
    }

    // MARK: - Running late (Go Later)

    /// The running-late choices on offer right now: Go Later only, once,
    /// and never one that runs the visit into sleep hours.
    var runningLateOptions: [Int] {
        guard let session, let store else { return [] }
        return RunningLate.options(
            for: session,
            rhythm: store.plan.rhythm(at: session.day),
            pending: store.plan.pendingBedtime,
            now: Date(),
            calendar: .current
        )
    }

    /// "Running late" (FLOW, Flow 2). The apps stay locked, a real one-off
    /// alarm rings in `minutes`, and the lock deadline moves with it.
    func runningLate(by minutes: Int, now: Date = Date()) {
        guard let current = session, let store,
              runningLateOptions.contains(minutes)
        else { return }

        ringer.stop()
        let updated = RunningLate.apply(minutes, to: current, now: now)
        session = updated
        persist()

        store.plan.oneOffAlarms.append(
            OneOffAlarm(kind: .runningLate, slotID: updated.slotID, fireDate: updated.runningLateUntil ?? now)
        )
        store.record(.rescheduled, sessionID: updated.id, detail: "running late +\(minutes)")

        // The lock stays on, now until the moved deadline.
        applyShield(for: updated)
        scheduleMissedNotice(for: updated)
        Haptics.soft()
        startTicking()
        Task { await syncAlarms() }
    }

    /// Brings the decision back when the running-late alarm rings.
    func resolveElapsedRunningLate(at now: Date = Date()) {
        guard var current = session, RunningLate.hasElapsed(current, at: now) else { return }
        current.state = .awaitingDecision
        current.runningLateUntil = nil
        session = current
        persist()
        Haptics.medium()
        startRingingIfFrontmost()
    }

    /// Takes the running-late alarm back off once it is no longer wanted.
    private func clearRunningLateAlarm(for session: GymSession) {
        guard let store,
              store.plan.oneOffAlarms.contains(where: { $0.kind == .runningLate && $0.slotID == session.slotID })
        else { return }
        store.plan.oneOffAlarms.removeAll { $0.kind == .runningLate && $0.slotID == session.slotID }
        Task { await syncAlarms() }
    }

    // MARK: - Ignored alarms

    private func scheduleMissedNotice(for session: GymSession) {
        guard MissedNotice.stands(for: session.state), session.isMakeUpOffer != true else { return }
        let day = session.day
        let deadline = session.effectiveLockDeadline
        let message = MissedNotice.message(forAlarmAt: session.alarmTime)
        Task { [notifier] in
            await notifier.scheduleMissedNotice(day: day, at: deadline, message: message)
        }
    }

    /// Ends a session nobody answered once its lock deadline has passed
    /// (FLOW, Flow 1 and 2): `.missed` on the alarm's day, the shield off,
    /// the slot resolved, and the "pick a day" notice. Runs from the ticker,
    /// on every foreground and on restore.
    func endIgnoredSessionIfNeeded(now: Date = Date()) {
        guard let current = session,
              LeftoverSession.action(for: current, now: now, calendar: .current) == .endAsMissed
        else { return }
        endIgnoredSession(current, now: now)
    }

    private func endIgnoredSession(_ ignored: GymSession, now: Date) {
        var current = ignored
        current.state = .missed
        current.snoozeExpiresAt = nil
        current.runningLateUntil = nil
        session = current

        store?.log.record(
            SessionOutcome(date: now, kind: .missed, sessionID: current.id, countsOn: current.day)
        )
        store?.record(.missed, sessionID: current.id, detail: "alarm ignored")
        releaseShield(sessionID: current.id)
        markSlotResolved(current, at: now)
        clearRunningLateAlarm(for: current)
        clearSnoozeRealert()

        // Usually already waiting, scheduled at the ring. Sent now only if it
        // somehow is not (a session saved before this existed).
        let day = current.day
        let message = MissedNotice.message(forAlarmAt: current.alarmTime)
        Task { [notifier] in
            await notifier.cancelSnoozeRefire()
            await notifier.ensureMissedNotice(day: day, message: message)
        }

        isEndingIgnoredAlarm = true
        endSession(clearingAnchor: true)
        isEndingIgnoredAlarm = false
    }

    /// A live session from an earlier day, found when a new alarm starts.
    private func endLeftover(_ leftover: GymSession, now: Date) {
        if !leftover.state.hasCommitted {
            endIgnoredSession(leftover, now: now)
        } else {
            // Committed and never finished: dropped with nothing recorded,
            // exactly as a relaunch treats a stale session.
            if shield.isShielded { releaseShield(sessionID: leftover.id) }
            endSession(clearingAnchor: true)
        }
    }

    // MARK: - The skip screen for a day

    /// Opens the skip screen for a day with no session running: from the
    /// "pick a day" notice, or after a gym day the phone was off for. Until
    /// the skip screen is rebuilt this is the existing "can't today" screen.
    /// Nothing is recorded unless the user picks something there.
    func openSkipScreen(for day: Date, fromBanner: Bool = false) {
        guard let store, !isSessionLive else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let rhythm = store.plan.rhythm(at: start, calendar: calendar)
        let slot = store.plan.enabledSlots.first
        let alarmTime = rhythm.lockAlarmTime

        var offer = GymSession(
            day: start,
            slotID: slot?.id,
            alarmTime: alarmTime,
            isMorningSession: SessionDaypart(alarmTime).usesSleepRhythm,
            timeToGymMinutes: rhythm.windowMinutes,
            state: .cantToday
        )
        offer.flowMode = rhythm.flowMode
        offer.isMakeUpOffer = true
        session = offer
        persist()
        store.record(.cantToday, sessionID: offer.id, detail: "skip screen offered")
        if !fromBanner { noteSkipScreenShown() }
    }

    /// Acts on a tapped non-alarm notification: "pick a day" and "you left
    /// after" open the skip screen for their day; the workout-done line lands
    /// on Progress. None of them ever starts a session.
    func openPendingSkipScreenIfNeeded() {
        guard !isPaused, let store, let entry = store.pendingNotificationRoute else { return }
        switch entry.route {
        case let .workoutDone(day):
            _ = store.takePendingNotificationRoute()
            openProgressSpotlight(for: day)
        case .streakAtRisk, .freezeEarned:
            // Both open Home, where the banner and the freeze count live.
            _ = store.takePendingNotificationRoute()
            if let current = session, current.state.isResolved, current.isMakeUpOffer != true {
                endSession()
            }
            requestedTab = .home
        case let .missed(day), let .leftEarly(day):
            // A finished morning still on screen gives way.
            if let current = session, current.state.isResolved, current.isMakeUpOffer != true {
                endSession()
            }
            guard !isSessionLive else { return }
            _ = store.takePendingNotificationRoute()
            openSkipScreen(for: day)
        default:
            break
        }
    }

    /// Setup is done, so the plan counts from now. If today's gym time was
    /// already over, no alarm was ever going to ring for it, so it is not a
    /// day to make up.
    func beginPlan(now: Date = Date()) {
        guard let store else { return }
        let calendar = Calendar.current
        defaults.set(now, forKey: Key.missedCheckSince)
        let time = store.plan.rhythm(at: now, calendar: calendar).lockAlarmTime
        guard let ring = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: now),
              ring <= now
        else { return }
        var offered = Set(defaults.stringArray(forKey: Key.offeredMissedDays) ?? [])
        offered.insert(SessionResume.dayKey(for: calendar.startOfDay(for: now), calendar: calendar))
        defaults.set(Array(offered), forKey: Key.offeredMissedDays)
    }

    /// The phone was off and the alarm never rang (FLOW, Flow 1 edge cases):
    /// nothing is recorded, and the skip screen is offered once for the
    /// first such gym day this week.
    @discardableResult
    func offerMissedGymDayIfNeeded(now: Date = Date()) -> Date? {
        guard let store, !isSessionLive, !isPaused,
              store.stage == .home, store.plan.hasBeenReviewed
        else { return nil }
        // Nothing rang on a frozen week, and nothing was meant to.
        if let end = store.frozenWeekEnd, now < end { return nil }

        let calendar = Calendar.current
        let since: Date
        if let stored = defaults.object(forKey: Key.missedCheckSince) as? Date {
            since = stored
        } else {
            since = now
            defaults.set(now, forKey: Key.missedCheckSince)
        }

        let offered = Set(defaults.stringArray(forKey: Key.offeredMissedDays) ?? [])
        var handled = Set(store.log.outcomes.map { $0.countingDay(calendar: calendar) })
        handled.formUnion(
            store.events.events.filter { $0.kind == .alarmFired }.map { calendar.startOfDay(for: $0.at) }
        )
        for key in offered {
            if let day = NotificationRoute.day(fromKey: key, calendar: calendar) { handled.insert(day) }
        }

        guard let day = MissedDayCheck.unhandledGymDay(
            now: now,
            plan: store.plan,
            handledDays: handled,
            notBefore: max(since, AppInstallDate.resolve(defaults)),
            calendar: calendar
        ) else { return nil }

        // Once only, whatever the user does with it.
        var updated = offered
        updated.insert(SessionResume.dayKey(for: day, calendar: calendar))
        defaults.set(Array(updated), forKey: Key.offeredMissedDays)

        openSkipScreen(for: day)
        return day
    }

    // MARK: - Missions

    func availableCapabilities(camera: Bool, motion: Bool, speech: Bool) -> Set<MissionCapability> {
        var set: Set<MissionCapability> = []
        if camera { set.insert(.camera) }
        if motion { set.insert(.motion) }
        if speech { set.insert(.speech) }
        return set
    }

    /// Chooses a mission the device can actually verify, avoiding a repeat.
    func assignMission(capabilities: Set<MissionCapability>? = nil) {
        guard var current = session, let store else { return }

        let usable = capabilities ?? [.motion]
        let previous = store.plan.recentMissions.last

        let chosen = ActivationMissionType.next(
            available: usable,
            excluding: previous,
            allowingOwnershipMissions: store.usesGymBag
        ) ?? ActivationMissionType.universalFallback

        current.mission = chosen
        current.missionStartedAt = Date()
        current.mirrorPhraseIndex = Int.random(in: 0..<ActivationMissionType.mirrorPhrases.count)
        current.state = .activationMission
        session = current

        store.rememberMission(chosen)
        persist()
    }

    /// "Another mission." Always available, so nobody is ever trapped.
    func rerollMission(capabilities: Set<MissionCapability>) {
        guard var updated = session else { return }

        let candidates = ActivationMissionType.candidates(
            available: capabilities,
            excluding: updated.mission,
            allowingOwnershipMissions: store?.usesGymBag ?? false
        )

        let chosen = candidates.randomElement() ?? ActivationMissionType.universalFallback
        updated.mission = chosen
        updated.missionStartedAt = Date()
        updated.mirrorPhraseIndex = Int.random(in: 0..<ActivationMissionType.mirrorPhrases.count)
        session = updated

        store?.rememberMission(chosen)
        persist()
        Haptics.tap()
    }

    func chooseMission(_ mission: ActivationMissionType) {
        guard var current = session else { return }
        current.mission = mission
        current.missionStartedAt = Date()
        session = current
        store?.rememberMission(mission)
        persist()
        Haptics.tap()
    }

    func completeMission() {
        guard var current = session else { return }
        current.missionCompletedAt = Date()
        session = current
        store?.record(.missionCompleted, sessionID: current.id, detail: current.mission?.rawValue)
        Haptics.commit()
        beginPreparation()
    }

    func skipMission() {
        beginPreparation()
    }

    // MARK: - Preparation

    /// Opens the window and sets the one true deadline.
    ///
    /// This is also where GymLock goes quiet. From here to the gym the only
    /// things that should happen without the user asking are one departure
    /// notification, one deadline reminder, and the automatic unlock on arrival.
    func beginPreparation() {
        guard var current = session else { return }

        let now = Date()
        current.state = .preparing
        if current.committedAt == nil { current.committedAt = now }
        // The scheduled arrival: ring plus Time to Gym. A snooze or a slow
        // mission does not buy extra time.
        current.deadline = current.preparationDeadline(committedAt: now)
        session = current

        persist()
        startTicking()
        beginWatchingForArrival()

        let gymBy = TimeOfDay(from: current.deadline ?? now).displayString
        Task { [notifier] in
            await notifier.scheduleDeadlineReminder(at: current.deadline ?? now, gymBy: gymBy)
        }
    }

    // MARK: - Departure

    /// Marks the user as having left, either detected or self-declared.
    func markDeparted(detected: Bool) {
        guard var current = session, current.departedAt == nil else { return }

        current.departedAt = Date()
        current.state = .departed
        session = current

        isShowingDepartureMoment = true
        Haptics.tap()

        store?.record(.departed, sessionID: current.id)

        let previous = store?.lastDepartureMessageIndex
        Task { [notifier] in
            let used = await notifier.sendDeparture(previousIndex: previous)
            await MainActor.run {
                self.store?.lastDepartureMessageIndex = used
                if var updated = self.session {
                    updated.departureMessageIndex = used
                    self.session = updated
                    self.persist()
                }
            }
        }

        // The anchor has done its job; it is not kept a moment longer.
        location.endSession()
        if var updated = session {
            updated.anchor = nil
            session = updated
        }

        persist()
        beginWatchingForArrival()
    }

    func acknowledgeDeparture() {
        isShowingDepartureMoment = false
    }

    // MARK: - Expiry

    func handleExpiry() {
        guard var current = session else { return }
        guard current.state == .preparing || current.state == .departed else { return }

        current.state = .windowExpired
        session = current
        persist()

        Task { [notifier] in await notifier.cancelDeadlineReminder() }
    }

    /// "Still going" on the expired screen: a short grace period, not a restart.
    func grantGrace() {
        guard var current = session else { return }
        current.state = current.departedAt == nil ? .preparing : .departed
        current.deadline = Date().addingTimeInterval(Double(GymSession.graceMinutes) * 60)
        session = current
        persist()
        Haptics.tap()
    }

    // MARK: - Quick workout

    func offerQuickWorkout() {
        guard var current = session else { return }
        current.state = .quickWorkoutOffered
        session = current
        persist()
    }

    func leaveQuickWorkoutPicker() {
        guard var current = session else { return }
        current.state = current.deadline.map { $0 <= Date() } == true
            ? .windowExpired
            : .cantToday
        session = current
        persist()
    }

    /// Back from a running home workout that is not yet at 20 minutes (a mistaken start).
    ///
    /// The timer is thrown away and the user returns to the same screen the setup X goes to.
    /// Nothing is counted or recorded, so the monthly cap is untouched.
    func backOutOfQuickWorkout() {
        guard var current = session, current.state == .quickWorkoutActive,
              !current.homeWorkoutMinimumReached(at: Date()) else { return }
        current.quickWorkoutMinutes = nil
        current.quickWorkoutStartedAt = nil
        current.quickWorkoutDeadline = nil
        session = current
        leaveQuickWorkoutPicker()
        reconcileShieldWithSession()
    }

    /// Starts the home fallback.
    ///
    /// The shield stays on for the duration. The user chose a workout instead of
    /// the gym, not instead of the commitment. Greyed out at the monthly cap.
    func startQuickWorkout(minutes: Int) {
        guard var current = session, !homeWorkoutCapReached else { return }
        let now = Date()
        current.state = .quickWorkoutActive
        current.quickWorkoutMinutes = minutes
        current.quickWorkoutStartedAt = now
        current.quickWorkoutDeadline = now.addingTimeInterval(Double(minutes) * 60)
        session = current
        persist()
        Haptics.medium()

        location.endSession()
        reconcileShieldWithSession()
    }

    /// 20 minutes of the home workout are done (FLOW, Flow 4: the timer ends, the apps unlock).
    ///
    /// The timer has no upper limit, so the session stays in .quickWorkoutActive while the user
    /// keeps going; only the lock lifts. `reconcileShieldWithSession` keeps it off from here on.
    func quickWorkoutReachedMinimum() {
        guard let current = session, current.state == .quickWorkoutActive,
              current.homeWorkoutMinimumReached(at: Date()) else { return }
        releaseShield(sessionID: current.id)
    }

    /// Finishes a home workout.
    ///
    /// The timer ends and the apps unlock (FLOW, Flow 4). The day only counts
    /// when Apple Health confirms it or a camera progress photo lands, so the
    /// outcome is recorded unproven and a home visit follows it until midnight.
    func finishQuickWorkout(completed wasCompleted: Bool) {
        guard var current = session else { return }

        guard wasCompleted else {
            current.state = .missed
            session = current
            store?.log.record(SessionOutcome(kind: .missed, sessionID: current.id, countsOn: current.day))
            store?.record(.missed, sessionID: current.id)
            releaseShield(sessionID: current.id)
            endSession(clearingAnchor: true)
            return
        }

        let now = Date()
        let started = current.quickWorkoutStartedAt ?? now
        // The timer counts up with no upper limit: record the minutes actually done.
        let done = Int(now.timeIntervalSince(started) / 60)
        current.quickWorkoutMinutes = max(current.quickWorkoutMinutes ?? HomeWorkoutRules.defaultMinutes, done)
        current.state = .homeWorkoutAwaitingProof
        current.homeWorkoutFinishedAt = now
        // Up to 15 s of Apple Health first. Without Health to read, straight to the photo step.
        if health.isUsable {
            current.healthCheckEndsAt = now.addingTimeInterval(HomeWorkoutRules.healthCheckSeconds)
            current.photoStepStartedAt = nil
        } else {
            current.healthCheckEndsAt = nil
            current.photoStepStartedAt = now
        }
        session = current

        let outcome = SessionOutcome(
            kind: .homeWorkout,
            minutes: current.quickWorkoutMinutes,
            sessionID: current.id,
            countsOn: current.day,
            proof: .unproven
        )
        store?.log.record(outcome)
        store?.record(.quickWorkoutCompleted, sessionID: current.id)

        releaseShield(sessionID: current.id)
        persist()

        // The check that decides it: Health (any time today), or a photo taken
        // in the photo step within 10 minutes of "finish". Modelled as a home
        // visit so the settling rules are the gym's rules, with the timer's
        // start standing in for the arrival.
        let visit = GymVisit(
            outcomeID: outcome.id,
            sessionID: current.id,
            countsOn: current.day,
            arrivedAt: started,
            timeCounts: false,
            manualAt: started,
            isHome: true,
            photoDeadline: now.addingTimeInterval(HomeWorkoutRules.photoWindow)
        )
        visits.begin(visit)
        fetchWorkouts(around: started)
        Haptics.tap()
        evaluateVisits()
        runHealthCheck()
    }

    // MARK: - Home workout proof (FLOW, Flow 4)

    /// Reads Apple Health again every 5 s until the check ends: a watch can take a few seconds to
    /// hand its workout over. A workout that lands settles the visit and cancels this.
    private func runHealthCheck() {
        healthCheckTask?.cancel()
        healthCheckTask = nil
        guard let current = session, current.state == .homeWorkoutAwaitingProof,
              let ends = current.healthCheckEndsAt else { return }
        let started = current.quickWorkoutStartedAt ?? current.homeWorkoutFinishedAt ?? Date()
        let sessionID = current.id
        healthCheckTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let remaining = ends.timeIntervalSinceNow
                if remaining <= 0 { break }
                try? await Task.sleep(for: .seconds(min(5, remaining)))
                guard !Task.isCancelled, let self, self.session?.id == sessionID else { return }
                if ends.timeIntervalSinceNow > 0.5 { self.fetchWorkouts(around: started) }
            }
            guard !Task.isCancelled else { return }
            self?.endHealthCheck(sessionID: sessionID)
        }
    }

    /// The check ran out without a workout: the photo step opens.
    private func endHealthCheck(sessionID: UUID) {
        healthCheckTask = nil
        guard var current = session, current.id == sessionID,
              current.state == .homeWorkoutAwaitingProof, current.healthCheckEndsAt != nil else { return }
        current.healthCheckEndsAt = nil
        current.photoStepStartedAt = Date()
        session = current
        persist()
    }

    /// A relaunch in the middle of the check: resume the seconds left, or end it at once.
    private func resumeHealthCheckIfNeeded() {
        guard let current = session, current.state == .homeWorkoutAwaitingProof,
              let ends = current.healthCheckEndsAt else { return }
        if ends.timeIntervalSinceNow > 0 {
            runHealthCheck()
        } else {
            endHealthCheck(sessionID: current.id)
        }
    }

    /// Saves the photo-step photo to Progress (replacing today's photo, FLOW edge cases) and
    /// settles the visit. Returns whether the home workout now counts. The person check runs
    /// before this, in the photo step.
    func submitHomeWorkoutPhoto(_ data: Data, takenAt: Date) async -> Bool {
        guard let photos, let current = session,
              current.state == .homeWorkoutAwaitingProof || current.state == .homeWorkoutVerified else { return false }
        if current.state == .homeWorkoutVerified { return true }
        guard await photos.addReplacingDay(imageData: data, source: .camera, createdAt: takenAt) != nil else { return false }
        evaluateVisits()
        return session?.state == .homeWorkoutVerified
    }

    /// A counted home workout ends the morning on Home, where the done flow plays, the same as a
    /// counted gym day (Rishi, 2026-12-06: no "momentum saved" screen).
    func endHomeWorkoutOnHome() {
        healthCheckTask?.cancel()
        healthCheckTask = nil
        endSession(clearingAnchor: true)
        requestedTab = .home
    }

    /// "don't count it", or the 10 minutes ran out. Nothing counts now; the visit stays open, so a
    /// 20-min Apple Health workout found later today still counts.
    func endHomeWorkoutUncounted() {
        healthCheckTask?.cancel()
        healthCheckTask = nil
        if let current = session { markSlotResolved(current) }
        endSession(clearingAnchor: true)
    }

    // MARK: - Can't today

    func beginCantToday(from origin: CantTodayOrigin? = nil) {
        guard var current = session else { return }
        if let origin, current.state != .cantToday {
            cantTodayReturn = (current.id, current.state, origin)
        } else if origin == nil {
            cantTodayReturn = nil
        }
        current.state = .cantToday
        current.runningLateUntil = nil
        session = current
        store?.record(.cantToday, sessionID: current.id)
        markSlotResolved(current)
        persist()
        let day = current.day
        Task { [notifier] in await notifier.cancelMissedNotice(day: day) }
        clearRunningLateAlarm(for: current)
        clearSnoozeRealert()
        noteSkipScreenShown()
    }

    /// The X on the can't today screen. While the morning is still on (the lock is up), it goes
    /// back to where the screen was opened from: the alarm, the wake page, the trip page, or the
    /// closed-window pause. A morning that is already over (no way back) ends, as before.
    func leaveCantToday() {
        guard var current = session, current.state == .cantToday,
              let back = cantTodayReturn, back.sessionID == current.id,
              current.isMakeUpOffer != true else {
            cantTodayReturn = nil
            endSession()
            return
        }
        cantTodayReturn = nil
        switch back.origin {
        case .alarm:
            current.state = .awaitingDecision
        case .closedWindow:
            current.state = .windowExpired
        case .wakePage, .trip:
            current.state = back.state
        }
        session = current
        persist()
        // The "missed this morning" notice was cancelled when the screen opened; it stands again.
        scheduleMissedNotice(for: current)
    }

    // MARK: - The skip screen (FLOW, Flow 4)

    /// The one skip screen for the session's day: "can't today", the
    /// missed-alarm notice, "you left after", a missed rescheduled day, or a
    /// day the phone was off for. The heading and the order of the doors
    /// follow whether the week can still be reached.
    var skipScreen: SkipScreenPlan {
        guard let store, let day = session?.day else {
            return SkipScreenPlan(
                heading: "make it up. this keeps your streak.",
                moreNeeded: StreakPolicy.minimumGymDays,
                options: [.homeWorkout, .skip],
                rescheduleNote: nil
            )
        }
        return SkipRules.screen(
            log: store.log,
            plan: store.plan,
            weeklyGoal: store.weeklyGoal(forWeekContaining: day),
            day: day,
            now: Date(),
            calendar: .current
        )
    }

    /// The sleep schedule in force on `day`, as the user set it in the alarm settings.
    func rescheduleRhythm(for day: Date) -> MorningRhythm {
        store?.plan.rhythm(at: day, calendar: .current) ?? .default
    }

    /// Where today's workout can be moved to.
    var rescheduleChoices: [ReschedulePlanner.Choice] {
        guard let plan = store?.plan, let day = session?.day else { return [] }
        return ReschedulePlanner.choices(plan: plan, day: day, now: Date(), calendar: .current)
    }

    /// The usual lock-alarm time for `day`'s mode, as the picker's default.
    func rescheduleDefaultTime(for day: Date) -> TimeOfDay {
        guard let plan = store?.plan else { return TimeOfDay(hour: 6, minute: 30) }
        return ReschedulePlanner.defaultTime(plan: plan, on: day, calendar: .current)
    }

    func isRescheduleTimeAvailable(_ time: TimeOfDay, on day: Date) -> Bool {
        guard let plan = store?.plan else { return false }
        return ReschedulePlanner.isTimeAvailable(time, on: day, plan: plan, now: Date(), calendar: .current)
    }

    var homeWorkoutsUsedThisMonth: Int {
        guard let store else { return 0 }
        return HomeWorkoutRules.usedThisMonth(log: store.log, now: Date())
    }

    var homeWorkoutCapReached: Bool {
        guard let store else { return false }
        return HomeWorkoutRules.atCap(log: store.log, now: Date())
    }

    /// Pending reschedules, for the alarm screen and cancelling.
    var pendingReschedules: [OneOffAlarm] {
        guard let store else { return [] }
        return store.plan.oneOffAlarms.filter { $0.kind == .reschedule && $0.isActive(at: Date()) }
    }

    /// A real reschedule (FLOW, Flow 4): a one-off alarm of kind `.reschedule`
    /// that runs that day exactly like a gym day — lock, session, arrival,
    /// workout done. Apps unlock now; today is given up (`.rescheduled`,
    /// which does not count and keeps the comeback line true).
    func reschedule(to day: Date, at time: TimeOfDay, now: Date = Date()) {
        guard var current = session, current.state == .cantToday, let store else { return }
        guard isRescheduleTimeAvailable(time, on: day) else { return }
        guard let fireDate = Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day) else { return }

        let alarm = OneOffAlarm(
            kind: .reschedule,
            slotID: store.plan.primaryAlarmSlot?.id,
            fireDate: fireDate,
            originDay: current.day
        )
        store.plan.oneOffAlarms.append(alarm)

        store.log.record(SessionOutcome(kind: .rescheduled, sessionID: current.id, countsOn: current.day))
        store.record(
            .rescheduled,
            sessionID: current.id,
            detail: "reschedule to \(day.formatted(.dateTime.weekday(.wide)).lowercased()) \(time.clockString)"
        )

        current.state = .rescheduled
        session = current
        releaseShield(sessionID: current.id)
        let oldDay = current.day
        Task { [notifier] in await notifier.cancelMissedNotice(day: oldDay) }
        clearRunningLateAlarm(for: current)
        scheduleComebackIfEnabled()
        endSession(clearingAnchor: true)
        // The morning ends on Home, where the card says where the workout moved.
        requestedTab = .home
        Task { await syncAlarms() }
    }

    /// Cancelling a pending reschedule is allowed; it turns into a skip on
    /// the day the workout was moved from (FLOW, Flow 4 edge cases).
    func cancelReschedule(_ alarmID: UUID, now: Date = Date()) {
        guard let store,
              let index = store.plan.oneOffAlarms.firstIndex(where: { $0.id == alarmID && $0.kind == .reschedule })
        else { return }
        let alarm = store.plan.oneOffAlarms.remove(at: index)

        let day = alarm.originDay ?? Calendar.current.startOfDay(for: alarm.fireDate)
        store.log.record(SessionOutcome(date: now, kind: .skipped, countsOn: day))
        store.record(.cantToday, detail: "reschedule cancelled")
        Task { await syncAlarms() }
    }

    /// The shield follows the resolution, always. Nobody gets trapped because
    /// they legitimately could not go.
    func resolveCantToday(_ resolution: CantTodayResolution) {
        guard var current = session else { return }
        current.cantTodayResolution = resolution

        switch resolution {
        case .homeWorkout:
            current.state = .quickWorkoutOffered
            session = current
            persist()

        case .skip:
            current.state = .completed
            session = current
            releaseShield(sessionID: current.id)
            store?.log.record(SessionOutcome(kind: .skipped, sessionID: current.id, countsOn: current.day))
            store?.record(.cantToday, sessionID: current.id, detail: "skipped")
            scheduleComebackIfEnabled()
            endSession(clearingAnchor: true)
            // The morning ends on Home, where the card says what the skip means for the week.
            requestedTab = .home
        }
    }

    // MARK: - Freezes and streak at risk (FLOW, Flows 5 and 6)

    /// Runs after every streak evaluation: a workout counted, a reschedule
    /// set or cancelled, a plan change, a foreground, a day change.
    ///
    /// Pauses or restores the gym alarms when a planned freeze starts, is
    /// refunded, or its week ends, and moves the at-risk and freeze notices.
    /// The app can't run at 10:00 to check, so the next at-risk notice is
    /// predicted now and withdrawn the moment the week is safe.
    func streakDidRefresh(now: Date = Date()) {
        guard let store, !isPaused else { return }

        // Only once alarms have been pushed at least once; the launch sync
        // does the first push.
        if let last = lastPausedUntil, last != store.frozenWeekEnd {
            lastPausedUntil = .some(store.frozenWeekEnd)
            Task { await syncAlarms() }
        }

        let calendar = Calendar.current
        let stored = defaults.object(forKey: Key.atRiskFireDate) as? Date
        let sentToday = stored.map { $0 <= now && calendar.isDate($0, inSameDayAs: now) } ?? false
        let notice = StreakRisk.nextNotice(
            log: store.log,
            plan: store.plan,
            streakWeeks: store.streak.weeks,
            weeklyGoal: store.streak.weeklyGoal,
            isWeekFrozen: store.streak.isLiveWeekPreArmed,
            freezesHeld: store.streak.freezesAvailable,
            sawMakeUpToday: sawMakeUpToday(now: now),
            alreadySentToday: sentToday,
            todayInProgress: isTodayInProgress(now: now),
            now: now,
            calendar: calendar
        )
        if let notice {
            defaults.set(notice.fireDate, forKey: Key.atRiskFireDate)
        } else if !sentToday {
            defaults.removeObject(forKey: Key.atRiskFireDate)
        }

        let freezeNotices = FreezeNotice.upcoming(joined: store.joinedAt, plan: store.plan, now: now, calendar: calendar)
        let freezeChanged = freezeNotices != freezeNoticeSignature
        freezeNoticeSignature = freezeNotices

        streakNoticeTask?.cancel()
        streakNoticeTask = Task { [notifier] in
            if let notice {
                await notifier.scheduleStreakAtRisk(at: notice.fireDate, body: notice.body)
            } else {
                await notifier.cancelStreakAtRisk()
            }
            if freezeChanged {
                await notifier.replaceFreezeNotices(freezeNotices)
            }
        }
    }

    /// Records that the "make it up" screen was shown today, which quiets
    /// the at-risk notification for the rest of the day.
    private func noteSkipScreenShown(now: Date = Date()) {
        guard skipScreen.isMakeItUp else { return }
        defaults.set(Calendar.current.startOfDay(for: now), forKey: Key.sawMakeUpDay)
        streakDidRefresh(now: now)
    }

    private func sawMakeUpToday(now: Date) -> Bool {
        guard let day = defaults.object(forKey: Key.sawMakeUpDay) as? Date else { return false }
        return Calendar.current.isDate(day, inSameDayAs: now)
    }

    /// A morning under way or a gym visit still open: today is still a
    /// chance, whatever the clock says.
    private func isTodayInProgress(now: Date) -> Bool {
        if let current = session, current.state.isLive, current.isMakeUpOffer != true,
           Calendar.current.isDate(current.day, inSameDayAs: now) {
            return true
        }
        return visits.openVisit(now: now, calendar: .current) != nil
    }

    /// The Home warning, while the streak is at risk (FLOW, Flow 6). Whether
    /// the hero card gives way to it is `HeroMomentResolver.riskOnHome`.
    var streakRiskBanner: StreakRiskBanner? { streakRiskBanner(now: Date()) }

    func streakRiskBanner(now: Date) -> StreakRiskBanner? {
        guard let store else { return nil }
        #if DEBUG
        if let preview = StreakRiskPreview.shared.current(store: store) { return preview }
        #endif
        return StreakRisk.banner(
            log: store.log,
            plan: store.plan,
            streakWeeks: store.streak.weeks,
            weeklyGoal: store.streak.weeklyGoal,
            isWeekFrozen: store.streak.isLiveWeekPreArmed,
            freezesHeld: store.streak.freezesAvailable,
            homeWorkoutsUsed: HomeWorkoutRules.usedThisMonth(log: store.log, now: now),
            sawMakeUpToday: sawMakeUpToday(now: now),
            todayInProgress: isTodayInProgress(now: now),
            now: now,
            calendar: .current
        )
    }

    /// The ways out that can really be used at `now`, by the same planner the
    /// reschedule picker uses.
    func streakRiskActions(for risk: StreakRiskBanner, now: Date) -> StreakRiskActions {
        let choices = store.map { ReschedulePlanner.choices(plan: $0.plan, day: now, now: now, calendar: .current) } ?? []
        return StreakRiskActions(risk: risk, choices: choices)
    }

    /// "reschedule for today": the skip screen for today, straight on the
    /// reschedule picker.
    func rescheduleForTodayFromBanner() {
        guard !isSessionLive else { return }
        openSkipScreen(for: Date(), fromBanner: true)
        wantsReschedulePicker = isSessionLive
    }

    /// "home workout · N left this month": the home workout picker for today.
    func homeWorkoutFromBanner() {
        guard !isSessionLive, !homeWorkoutCapReached else { return }
        openSkipScreen(for: Date(), fromBanner: true)
        guard isSessionLive else { return }
        resolveCantToday(.homeWorkout)
    }

    func consumeReschedulePicker() {
        wantsReschedulePicker = false
    }

    private func scheduleComebackIfEnabled() {
        guard let store, store.profile.comebackModeEnabled else { return }
        guard let next = store.plan.nextOccurrence() else { return }

        Task { [notifier] in
            await notifier.scheduleComeback(at: next.fireDate)
        }
    }

    // MARK: - Finishing

    /// Closes out the morning and clears every session-scoped resource.
    func endSession(clearingAnchor: Bool = true, keepingReminders: Bool = false) {
        ticker?.cancel()
        ticker = nil
        healthCheckTask?.cancel()
        healthCheckTask = nil
        // A later arrival is then a visit with no alarm.
        arrival.endWatching()

        // No morning ends with the alarm still going.
        ringer.stop()
        clearSnoozeRealert()

        // Before the session is thrown away: remember that this slot is done
        // for today, so the clock check cannot resurrect it ten minutes later.
        if let current = session, current.state.isResolved {
            markSlotResolved(current)
        }

        if clearingAnchor { location.endSession() }

        // The "pick a day" notice only stands for an alarm nobody answered.
        if let current = session, !isEndingIgnoredAlarm {
            let day = current.day
            Task { [notifier] in await notifier.cancelMissedNotice(day: day) }
        }

        // Belt and braces: no session may end with a shield still standing.
        if shield.isShielded { releaseShield(sessionID: session?.id) }

        isShowingDepartureMoment = false
        cantTodayReturn = nil
        session = nil
        defaults.removeObject(forKey: Key.session)

        #if DEBUG
        // A test morning is over: the user's own alarm settings come back.
        debugRestorePlanIfNeeded()
        #endif

        // The geofence stays armed for the next morning; only the per-session
        // callbacks are torn down.
        armArrivalIfPossible()
        // The plan ended during this morning. Now it stops.
        if !isMembershipOpen { pausePlan() }

        guard !keepingReminders else { return }
        Task { [notifier] in await notifier.cancelSessionNotifications() }
    }

    func acknowledgeResult() {
        endSession(clearingAnchor: true)
    }

    /// A verified arrival ends the morning on Home, where the hero card shows the apps unlocked
    /// and the gym timer (Rishi, 2026-11-30: there is no arrival screen).
    func endArrivalOnHome() {
        endSession(clearingAnchor: true)
        requestedTab = .home
    }

    // MARK: - Persistence

    private func persist() {
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        defaults.set(data, forKey: Key.session)
    }

    /// Rebuilds an interrupted morning.
    private func restore() {
        guard let data = defaults.data(forKey: Key.session),
              let stored = try? JSONDecoder().decode(GymSession.self, from: data)
        else { return }

        // An alarm nobody answered ends as missed, even if the app was killed
        // the whole time.
        if LeftoverSession.action(for: stored, now: Date(), calendar: .current) == .endAsMissed {
            session = stored
            endIgnoredSession(stored, now: Date())
            return
        }

        // Anything else from a previous day is stale, and a stale session must
        // never keep a shield alive. An open skip screen for a past day stays.
        let isCurrent = Calendar.current.isDateInToday(stored.day) || stored.isMakeUpOffer == true
        guard isCurrent, stored.state.isLive else {
            defaults.removeObject(forKey: Key.session)
            if shield.isShielded { releaseShield(sessionID: stored.id) }
            return
        }

        session = stored

        if let anchor = stored.anchor, stored.departedAt == nil {
            location.resume(from: anchor) { [weak self] in
                Task { @MainActor in self?.markDeparted(detected: true) }
            }
        }

        // A dwell interrupted by a relaunch picks up where it was rather than
        // starting its two minutes again.
        if stored.state == .approachingGym, let candidateAt = stored.arrivalCandidateAt {
            beginWatchingForArrival()
            arrival.resumeConfirming(since: candidateAt)
        } else if stored.state == .preparing || stored.state == .departed {
            beginWatchingForArrival()
        }

        if stored.hasExpired, stored.state == .preparing || stored.state == .departed {
            handleExpiry()
        }

        // A snooze survives termination: the expiry is an absolute date, so a
        // relaunch either resumes the remaining seconds or resolves it at once.
        // Running late works the same way.
        resolveElapsedSnooze()
        resolveElapsedRunningLate()
        resumeHealthCheckIfNeeded()

        reconcileShieldWithSession()
        startTicking()
    }

    // MARK: - Ticking

    /// A one-second loop watching only the moments the flow must react to on its
    /// own: the deadline and the shield failsafe.
    private func startTicking() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            var sinceFailsafeCheck = 0

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }

                sinceFailsafeCheck += 1
                let shouldCheckFailsafe = sinceFailsafeCheck >= 60
                if shouldCheckFailsafe { sinceFailsafeCheck = 0 }

                await MainActor.run {
                    self.tick()
                    if shouldCheckFailsafe { self.enforceShieldFailsafe() }
                }
            }
        }
    }

    private func tick() {
        evaluateVisits()
        guard let current = session else {
            ticker?.cancel()
            ticker = nil
            return
        }

        if LeftoverSession.action(for: current, now: Date(), calendar: .current) == .endAsMissed {
            endIgnoredSessionIfNeeded()
            return
        }

        if current.state == .snoozed {
            resolveElapsedSnooze()
            return
        }

        if current.state == .runningLate {
            resolveElapsedRunningLate()
            return
        }

        guard current.state == .preparing || current.state == .departed else { return }

        if current.hasExpired {
            handleExpiry()
            return
        }
    }

    // MARK: - Debug access

    #if DEBUG
    /// Narrow windows onto private state for the simulator, which lives in a
    /// separate file and so cannot reach `private` members directly.
    ///
    /// Each one is a thin passthrough to the real path rather than a shortcut
    /// around it — a simulator that takes a different route through the state
    /// machine tests nothing worth knowing.
    var debugStore: AppStore? { store }

    func debugReplace(_ updated: GymSession) {
        session = updated
        persist()
    }

    func debugNoteCandidate() {
        noteArrivalCandidate()
    }

    /// Undoes a candidate without confirming it — the drive-by outcome.
    func debugCancelCandidate() {
        guard var current = session, current.state == .approachingGym else { return }
        current.state = current.departedAt == nil ? .preparing : .departed
        current.arrivalCandidateAt = nil
        session = current
        persist()
    }

    func debugEnforceFailsafe() {
        enforceShieldFailsafe()
    }

    var debugResolvedSlotKeys: Set<String> { resolvedSlotKeys }

    func debugMarkResolved(_ session: GymSession, at now: Date = Date()) {
        markSlotResolved(session, at: now)
    }

    func debugClearResolvedSlots() {
        defaults.removeObject(forKey: Key.resolvedSlots)
    }

    func debugReconcileWindDown() {
        reconcileWindDown()
    }

    /// Forgets which days were offered after the phone was off, and starts
    /// the check from `since`.
    func debugBeginVisit(
        arrivedAt: Date,
        countsOn: Date,
        timeCounts: Bool = true,
        manualAt: Date? = nil,
        evaluateAt: Date? = nil
    ) -> GymVisit {
        let outcome = SessionOutcome(date: arrivedAt, kind: .showedUp, countsOn: countsOn, proof: .unproven)
        store?.log.record(outcome)
        return beginVisit(
            outcomeID: outcome.id,
            sessionID: nil,
            countsOn: countsOn,
            arrivedAt: arrivedAt,
            timeCounts: timeCounts,
            manualAt: manualAt,
            evaluateAt: evaluateAt
        )
    }

    func debugResetMissedDayCheck(since: Date) {
        defaults.removeObject(forKey: Key.offeredMissedDays)
        defaults.set(since, forKey: Key.missedCheckSince)
        defaults.set(since, forKey: AppInstallDate.key)
    }
    #endif
}
