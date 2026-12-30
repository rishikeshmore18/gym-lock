import Foundation
import Observation

/// Where the user currently is in the app's lifecycle.
enum AppStage: String, Codable {
    case onboarding
    case scheduleSetup
    case home
}

/// Single source of truth for user-entered onboarding data, the schedule,
/// and which stage of the app should be on screen.
///
/// Persistence is deliberately narrow: only values the user would expect to
/// survive a relaunch are written to `UserDefaults`.
@Observable
final class AppStore {
    private enum Key {
        static let name = "gymlock.userName"
        static let stage = "gymlock.stage"
        static let schedule = "gymlock.schedule"
        static let profile = "gymlock.profile"
        static let plan = "gymlock.morningPlan"
        static let log = "gymlock.momentumLog"
        static let departureMessage = "gymlock.lastDepartureMessage"
        static let gym = "gymlock.primaryGym"
        static let events = "gymlock.sessionEvents"
        static let blockedAppsConfigured = "gymlock.blockedAppsConfigured"
        static let streakVault = "gymlock.streakVault"
    }

    private let defaults: UserDefaults

    var userName: String {
        didSet { defaults.set(userName, forKey: Key.name) }
    }

    var stage: AppStage {
        didSet { defaults.set(stage.rawValue, forKey: Key.stage) }
    }

    var schedule: GymSchedule {
        didSet {
            persistSchedule()
            refreshStreak()
        }
    }

    /// Everything the user told GymLock while building their system.
    var profile: OnboardingProfile {
        didSet { persistProfile() }
    }

    /// When GymLock acts: the sleep rhythm, the alarm slots, and the night lock.
    ///
    /// This extends the profile rather than competing with it. The profile is
    /// what the user said about themselves; the plan is the schedule they are
    /// actually running, seeded from those answers.
    var plan: MorningPlan {
        didSet {
            persist(plan, forKey: Key.plan)
            refreshStreak()
        }
    }

    /// The honest ledger of what happened on each planned session.
    var log: MomentumLog {
        didSet {
            persist(log, forKey: Key.log)
            refreshStreak()
        }
    }

    /// What the streak remembers between evaluations: banked freezes and the
    /// weeks they protected. The count itself is never stored — see `streak`.
    private(set) var streakVault: StreakVault {
        didSet { persist(streakVault, forKey: Key.streakVault) }
    }

    /// The streak, in kept weeks, as every screen shows it.
    ///
    /// Derived from the ledger by `StreakEngine` and refreshed whenever the
    /// ledger, the plan or the schedule changes, and on every foreground so a
    /// week that ended overnight is ruled on before anyone reads the number.
    /// Held as stored state rather than recomputed in every view body because
    /// evaluation can *spend* a freeze, and a side effect belongs in one place.
    private(set) var streak: StreakSnapshot = .empty

    /// Called after every streak evaluation, so the coordinator can move the
    /// streak-at-risk and freeze notifications and pause or restore the gym
    /// alarms. Not persisted.
    @ObservationIgnored var onStreakRefreshed: (() -> Void)?

    /// The gym the user actually goes to.
    ///
    /// The one extra thing they configure for automatic arrival detection, set
    /// once from a map search. V1 keeps a single primary gym; the field is
    /// singular rather than a list because two gyms is a real but much rarer
    /// case, and guessing at it now would complicate every arrival decision.
    var primaryGym: GymLocation? {
        didSet {
            if let primaryGym {
                persist(primaryGym, forKey: Key.gym)
            } else {
                defaults.removeObject(forKey: Key.gym)
            }
        }
    }

    /// The behavioural record that will power the activity grid.
    var events: SessionEventLog {
        didSet { persist(events, forKey: Key.events) }
    }

    /// Whether the user has been through the blocked-apps picker.
    ///
    /// Asked exactly once. Nobody should be choosing a blocklist at 6:30 in the
    /// morning.
    var hasConfiguredBlockedApps: Bool {
        didSet { defaults.set(hasConfiguredBlockedApps, forKey: Key.blockedAppsConfigured) }
    }

    /// Index of the last departure message sent, so the next one differs.
    var lastDepartureMessageIndex: Int? {
        didSet {
            if let lastDepartureMessageIndex {
                defaults.set(lastDepartureMessageIndex, forKey: Key.departureMessage)
            } else {
                defaults.removeObject(forKey: Key.departureMessage)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        userName = defaults.string(forKey: Key.name) ?? ""

        if let raw = defaults.string(forKey: Key.stage), let stored = AppStage(rawValue: raw) {
            stage = stored
        } else {
            stage = .onboarding
        }

        if let data = defaults.data(forKey: Key.schedule),
           let decoded = try? JSONDecoder().decode(GymSchedule.self, from: data) {
            schedule = decoded
        } else {
            schedule = .default
        }

        if let data = defaults.data(forKey: Key.profile),
           let decoded = try? JSONDecoder().decode(OnboardingProfile.self, from: data) {
            profile = decoded
        } else {
            profile = .default
        }

        if let data = defaults.data(forKey: Key.plan),
           let decoded = try? JSONDecoder().decode(MorningPlan.self, from: data) {
            plan = decoded
        } else {
            plan = .default
        }

        if let data = defaults.data(forKey: Key.log),
           let decoded = try? JSONDecoder().decode(MomentumLog.self, from: data) {
            log = decoded
        } else {
            log = .empty
        }

        if let data = defaults.data(forKey: Key.gym),
           let decoded = try? JSONDecoder().decode(GymLocation.self, from: data) {
            primaryGym = decoded
        } else {
            primaryGym = nil
        }

        if let data = defaults.data(forKey: Key.events),
           let decoded = try? JSONDecoder().decode(SessionEventLog.self, from: data) {
            events = decoded
        } else {
            events = .empty
        }

        if let data = defaults.data(forKey: Key.streakVault),
           let decoded = try? JSONDecoder().decode(StreakVault.self, from: data) {
            streakVault = decoded
        } else {
            streakVault = .empty
        }

        hasConfiguredBlockedApps = defaults.bool(forKey: Key.blockedAppsConfigured)
        lastDepartureMessageIndex = defaults.object(forKey: Key.departureMessage) as? Int

        refreshStreak()
        // Before the wake-time repair, so the shift reads the rhythm the days
        // were chosen against.
        migrateSleepDaysToWakeDaysIfNeeded()
        migrateLegacyWakeTimeIfNeeded()
    }

    /// One-time move of sleep days from night-start keys to wake-day keys.
    /// The marker is saved with the plan, so it never shifts twice.
    func migrateSleepDaysToWakeDaysIfNeeded() {
        var migrated = plan
        guard SleepSchedule.migrateToWakeDays(&migrated) else { return }
        plan = migrated
        persist(plan, forKey: Key.plan)
    }

    /// One-time repair for plans whose wake time was really their gym alarm.
    /// Alarm times are left alone. Written explicitly, because a property set
    /// inside `init` does not run its `didSet`.
    func migrateLegacyWakeTimeIfNeeded() {
        var migrated = plan
        SleepRules.migrateLegacyWakeTime(&migrated, failureWindow: profile.failureWindow)
        guard migrated != plan else { return }
        plan = migrated
        persist(plan, forKey: Key.plan)
    }

    // MARK: - Streak

    /// Re-derives the streak and settles any weeks that completed since the
    /// last evaluation.
    ///
    /// The vault is only written back when evaluation actually changed it, so
    /// the common case — nothing new to rule on — costs one pass over the
    /// ledger and no disk write.
    func refreshStreak(now: Date = Date()) {
        var vault = streakVault
        let snapshot = StreakEngine.evaluate(
            log: log,
            plan: plan,
            schedule: schedule,
            vault: &vault,
            now: now,
            joined: joinedAt
        )
        if vault != streakVault { streakVault = vault }
        if snapshot != streak { streak = snapshot }
        onStreakRefreshed?()
    }

    /// The saved goal of the week containing `day`: the live week's goal for
    /// the live week, and the goal a past week was judged by for a day that
    /// counts on it (a Sunday 23:30 alarm whose visit lands after midnight).
    ///
    /// This is the one place any screen gets a week's goal. The live week is
    /// always `streak.weeklyGoal`, the number Home's Momentum card shows, so a
    /// receipt, a skip screen and Home can never disagree.
    func weeklyGoal(forWeekContaining day: Date, calendar: Calendar = .current) -> Int {
        let weekCalendar = ProgressAnalytics.displayCalendar(calendar)
        guard let start = StreakEngine.weekStart(containing: day, weekCalendar: weekCalendar),
              !weekCalendar.isDate(start, inSameDayAs: streak.liveWeekStart),
              let saved = streakVault.savedGoal(forWeekStarting: start, calendar: calendar)
        else { return streak.weeklyGoal }
        return saved
    }

    /// The days planned for the week: every enabled alarm's days, the same
    /// days the weekly goal counts (`StreakEngine`, `WeeklyGoals`). Week rows
    /// read this, never a copy of their own.
    var plannedGymDays: Set<Weekday> {
        plan.effectiveTrainingDays(fallback: schedule)
    }

    /// Every week's goal, past, live and future, for screens that show more
    /// than the live week (Progress, the month hero). Same numbers the streak
    /// judges by.
    var weeklyGoals: WeeklyGoals {
        WeeklyGoals(vault: streakVault, plan: plan, schedule: schedule, joinedAt: joinedAt)
    }

    /// The Progress month containing `date`, built exactly as the Progress
    /// tab builds it.
    func progressMonth(containing date: Date, now: Date = Date(), calendar: Calendar = .current) -> ProgressMonthSummary {
        ProgressAnalytics.monthSummary(
            containing: date,
            log: log,
            plan: plan,
            schedule: schedule,
            goals: weeklyGoals,
            now: now,
            calendar: calendar
        )
    }

    /// The day the user joined, which times their first year's freezes
    /// (FLOW, Flow 5).
    var joinedAt: Date { AppInstallDate.resolve(defaults) }

    /// When the live week ends, if it was frozen ahead of time. Until then
    /// the gym alarms are paused (FLOW, Flow 5).
    var frozenWeekEnd: Date? {
        guard streak.isLiveWeekPreArmed else { return nil }
        let weekCalendar = ProgressAnalytics.displayCalendar(.current)
        return weekCalendar.date(byAdding: .weekOfYear, value: 1, to: streak.liveWeekStart)
    }

    /// Spends one banked freeze on the current week, ahead of time.
    ///
    /// The Ladder behaviour: a user who already knows this week is lost can
    /// protect the streak now instead of hoping the automatic freeze catches
    /// it. Refunded by the engine if the week turns out kept after all.
    @discardableResult
    func armFreezeForThisWeek(now: Date = Date()) -> Bool {
        guard streak.canArmFreeze else { return false }
        var vault = streakVault
        vault.freezesAvailable -= 1
        vault.preArmedWeekStart = streak.liveWeekStart
        streakVault = vault
        refreshStreak(now: now)
        return true
    }

    // MARK: - Events

    /// Records a behavioural event.
    ///
    /// Everything here is emitted by the system as the morning unfolds. There
    /// is no manual logging anywhere in GymLock, and there must never be.
    func record(_ kind: SessionEventKind, sessionID: UUID? = nil, detail: String? = nil) {
        events.record(SessionEvent(sessionID: sessionID, kind: kind, at: Date(), detail: detail))
    }

    /// Whether the passive arrival system is fully configured.
    var isAutomaticArrivalReady: Bool { primaryGym != nil }

    /// Whether to ask an existing user with 1 or 2 gym days to add one.
    ///
    /// Asked on every open until they have 3. Their goal is 3 from the rule
    /// start either way; this only fixes the plan to match.
    var shouldAskToAddGymDay: Bool {
        stage == .home
            && plan.hasBeenReviewed
            && StreakPolicy.asksToAddGymDay(plannedGymDays: plan.gymDays.count)
    }

    // MARK: - Notification taps

    /// The last non-alarm notification the app was opened from, if any.
    ///
    /// Nothing reads it yet. The workout-done notification will use it to
    /// open Progress. Alarm taps never appear here.
    var pendingNotificationRoute: PendingNotificationRoute.Entry? {
        PendingNotificationRoute.peek(defaults: defaults)
    }

    /// Reads and clears it, so one tap is acted on once.
    func takePendingNotificationRoute() -> PendingNotificationRoute.Entry? {
        PendingNotificationRoute.take(defaults: defaults)
    }

    // MARK: - Morning plan

    /// Builds the plan out of the onboarding answers the first time it is
    /// needed, so the user is never asked something they already told us.
    func seedPlanIfNeeded() {
        guard plan.slots.isEmpty else { return }
        plan = MorningPlan.seeded(from: profile, schedule: schedule)
    }

    /// Whether gym-bag missions may be offered.
    ///
    /// Nothing in onboarding asks about a bag, and requiring everyone to own one
    /// would strand the people who do not. Until there is a real signal, the
    /// mission stays out of the pool.
    var usesGymBag: Bool { false }

    /// Records a mission so the same one is not handed out twice running.
    func rememberMission(_ mission: ActivationMissionType) {
        var recent = plan.recentMissions
        recent.append(mission)
        if recent.count > 6 { recent.removeFirst(recent.count - 6) }
        plan.recentMissions = recent
    }

    // MARK: - Sleep schedule

    /// Saves a new sleep schedule. A new bedtime starts from tomorrow night;
    /// `immediately` is only for the first bedtime, set during setup.
    func commitRhythm(_ updated: MorningRhythm, now: Date = Date(), immediately: Bool = false) {
        var next = plan
        next.applyRhythmChange(updated, now: now, calendar: .current, immediately: immediately)
        plan = next
        schedule.bedtime = plan.scheduledRhythm.bedtime
    }

    /// Folds in a pending bedtime once last night is over.
    func applyDuePendingBedtime(now: Date = Date()) {
        var next = plan
        guard next.applyDuePendingBedtime(now: now) else { return }
        plan = next
    }

    /// Whether to ask an existing user "when do you wake up?".
    var shouldAskForWakeTime: Bool {
        stage == .home && plan.needsWakeTimeAnswer
    }

    /// Stores their answer. Wake time applies at once; alarm times are not
    /// touched here.
    func answerWakeTime(_ wake: TimeOfDay) {
        var next = plan
        next.rhythm.wakeTime = wake
        next.rhythm.hasBeenSet = true
        next.needsWakeTimeAnswer = false
        plan = next
        profile.wakeTime = wake
    }

    /// Trimmed display name, falling back to a neutral greeting target.
    var greetingName: String {
        let trimmed = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "friend" : trimmed
    }

    var hasName: Bool {
        !userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func toggleTrainingDay(_ day: Weekday) {
        var days = schedule.trainingDays
        if days.contains(day) {
            days.remove(day)
        } else {
            days.insert(day)
        }
        schedule.trainingDays = days
    }

    private func persistSchedule() {
        guard let data = try? JSONEncoder().encode(schedule) else { return }
        defaults.set(data, forKey: Key.schedule)
    }

    private func persistProfile() {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: Key.profile)
    }

    private func persist<Value: Encodable>(_ value: Value, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    /// Folds the onboarding answers into the live schedule the rest of the app
    /// runs on, so the home screen reflects the system the user just built
    /// rather than the defaults.
    ///
    /// Training days are chosen by spreading the requested count across the week
    /// with rest days in between, which is a far better starting point than the
    /// first N weekdays and is still fully editable later.
    func applyProfileToSchedule() {
        schedule.gymTime = profile.failureTime
        schedule.bedtime = profile.bedtime
        schedule.trainingDays = Self.spreadTrainingDays(count: profile.targetWorkoutsPerWeek)
    }

    /// Picks `count` days spread as evenly as possible across the week,
    /// never fewer than 3 (FLOW, Flow 4).
    static func spreadTrainingDays(count: Int) -> Set<Weekday> {
        let ordered = Weekday.allCases
        let clamped = min(max(count, StreakPolicy.minimumGymDays), ordered.count)
        guard clamped < ordered.count else { return Set(ordered) }

        let stride = Double(ordered.count) / Double(clamped)
        let picked = (0..<clamped).map { step -> Weekday in
            let index = min(ordered.count - 1, Int((Double(step) * stride).rounded(.down)))
            return ordered[index]
        }
        return Set(picked)
    }

    /// Wipes stored progress. Used by the developer reset affordance in Settings.
    func resetAll() {
        userName = ""
        schedule = .default
        profile = .default
        plan = .default
        log = .empty
        events = .empty
        primaryGym = nil
        hasConfiguredBlockedApps = false
        lastDepartureMessageIndex = nil
        streakVault = .empty
        refreshStreak()
        OnboardingDraft.clear(defaults)
        stage = .onboarding
        if defaults === UserDefaults.standard { MembershipStore.shared.startOver() }
    }

    #if DEBUG
    /// Runs the freeze calendar from just before `grantDay` to `moment`, then
    /// puts the clock back to now, so a grant or an expiry can be watched
    /// without waiting for the date. Returns the freezes held afterwards.
    @discardableResult
    func debugRunFreezeCalendar(from start: Date, to moment: Date, holding: Int? = nil) -> Int {
        let calendar = Calendar.current
        var vault = streakVault
        if let holding { vault.freezesAvailable = holding }
        vault.freezeClock = start
        vault.freezeYear = calendar.component(.year, from: start)
        FreezeCalendar.settle(&vault, joined: joinedAt, upTo: moment, calendar: calendar)
        let held = vault.freezesAvailable
        vault.freezeClock = Date()
        vault.freezeYear = calendar.component(.year, from: Date())
        streakVault = vault
        refreshStreak()
        return held
    }

    /// Makes sure at least one freeze is held, for the planned-freeze step.
    func debugEnsureFreeze() {
        guard streakVault.freezesAvailable == 0 else { return }
        var vault = streakVault
        vault.freezesAvailable = 1
        streakVault = vault
        refreshStreak()
    }

    /// Drops in counted home workouts, spread over the last days of this
    /// calendar month, so the monthly cap can be exercised.
    func debugUseHomeWorkouts(_ count: Int, now: Date = Date()) {
        let calendar = Calendar.current
        var used = 0
        for offset in 0..<(count * 3) {
            guard used < count,
                  let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  calendar.isDate(day, equalTo: now, toGranularity: .month)
            else { continue }
            log.record(
                SessionOutcome(
                    date: day,
                    kind: .homeWorkout,
                    minutes: 20,
                    countsOn: calendar.startOfDay(for: day),
                    proof: .photo
                )
            )
            used += 1
        }
    }

    /// Forgets this month's counted home workouts, so the cap resets.
    func debugClearHomeWorkouts(now: Date = Date()) {
        let calendar = Calendar.current
        log.outcomes.removeAll {
            $0.kind == .homeWorkout && $0.counts
                && calendar.isDate($0.countingDay(calendar: calendar), equalTo: now, toGranularity: .month)
        }
    }

    /// Drops in a plausible gym so arrival can be exercised without a map.
    func debugSeedGym() {
        guard primaryGym == nil else { return }
        primaryGym = GymLocation(
            name: "Test Gym",
            subtitle: "debug fixture",
            latitude: 37.3349,
            longitude: -122.0090
        )
    }

    /// Turns this device into an existing user from before the 3-day rule:
    /// 2 gym days, some history, and a vault that has never seen the rule, so
    /// the next evaluation starts it next Monday. Freezes are reset too.
    func debugMakeLegacyUserWithTwoGymDays() {
        var updated = plan
        if updated.slots.isEmpty {
            updated.slots = [AlarmSlot(days: [.monday, .thursday], alarmTime: TimeOfDay(hour: 6, minute: 30))]
        } else if let index = updated.slots.firstIndex(where: { $0.id == updated.primaryAlarmSlot?.id }) {
            updated.slots[index].days = [.monday, .thursday]
            updated.slots[index].isEnabled = true
        }
        updated.hasBeenReviewed = true
        plan = updated

        if log.outcomes.isEmpty {
            log.record(SessionOutcome(date: Date().addingTimeInterval(-7 * 24 * 3600), kind: .showedUp))
        }
        streakVault = .empty
        refreshStreak()
    }

    /// Sets the primary alarm's days directly, bypassing the minimum, so the
    /// week rules can be exercised from any starting plan.
    func debugSetGymDays(_ days: Set<Weekday>) {
        var updated = plan
        guard let index = updated.slots.firstIndex(where: { $0.id == updated.primaryAlarmSlot?.id }) else {
            updated.slots = [AlarmSlot(days: days, alarmTime: TimeOfDay(hour: 6, minute: 30))]
            plan = updated
            return
        }
        updated.slots[index].days = days
        updated.slots[index].isEnabled = true
        plan = updated
    }
    #endif
}
