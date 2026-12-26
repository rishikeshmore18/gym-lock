#if DEBUG
import Foundation
import Observation

/// Shows the real streak-at-risk card on Home on any day of the week, for the Day Flow
/// Simulator.
///
/// The real rule (`StreakRisk.banner`) runs on a sample week held in memory. Nothing is written
/// to the user's log, plan or streak. The preview ends when the user makes a real choice from
/// the banner (a reschedule, a home workout or a skip), when another test runs, or on relaunch.
@MainActor
@Observable
final class StreakRiskPreview {
    static let shared = StreakRiskPreview()

    /// A sample week: Mon/Wed/Fri gym days and a 6-week streak.
    struct Sample {
        /// Days already counted, from Monday (0).
        var counted: [Int]
        /// The day the rule is asked about, from Monday (0), at 09:00.
        var day: Int
        var freezesHeld: Int
        var homeWorkoutsUsed: Int

        static let twoNeeded = Sample(counted: [0], day: 3, freezesHeld: 1, homeWorkoutsUsed: 1)
        static let lastDay = Sample(counted: [0, 2], day: 6, freezesHeld: 0, homeWorkoutsUsed: 1)
        static let homeWorkoutsUsedUp = Sample(
            counted: [0], day: 3, freezesHeld: 0, homeWorkoutsUsed: HomeWorkoutRules.monthlyLimit
        )

        /// What the real rule says about this sample week.
        func banner(now: Date = Date(), calendar: Calendar = .current) -> StreakRiskBanner? {
            let weekCalendar = ProgressAnalytics.displayCalendar(calendar)
            guard let monday = StreakEngine.weekStart(containing: now, weekCalendar: weekCalendar),
                  let dayStart = calendar.date(byAdding: .day, value: day, to: monday),
                  let moment = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart)
            else { return nil }

            var log = MomentumLog.empty
            for offset in counted {
                guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else { continue }
                log.record(SessionOutcome(date: date, kind: .showedUp, countsOn: date, proof: .photo))
            }
            var plan = MorningPlan.default
            plan.slots = [AlarmSlot(days: [.monday, .wednesday, .friday], alarmTime: TimeOfDay(hour: 6, minute: 30))]

            return StreakRisk.banner(
                log: log,
                plan: plan,
                streakWeeks: 6,
                weeklyGoal: 3,
                isWeekFrozen: false,
                freezesHeld: freezesHeld,
                homeWorkoutsUsed: homeWorkoutsUsed,
                sawMakeUpToday: false,
                todayInProgress: false,
                now: moment,
                calendar: calendar
            )
        }
    }

    private var banner: StreakRiskBanner?
    /// Counts the runs, so the card starts over (and taps again) each time a test is run.
    private(set) var runs = 0
    /// The user's real records when the preview started. A change means they made a choice.
    private var startLog = MomentumLog.empty
    private var startReschedules: Set<UUID> = []

    private init() {}

    func show(_ sample: Sample, store: AppStore) {
        startLog = store.log
        startReschedules = Self.reschedules(in: store.plan)
        banner = sample.banner()
        runs += 1
        HeroRotationStore.shared.forgetRiskHaptics()
    }

    func clear() {
        banner = nil
    }

    /// The banner Home shows in place of the real one, or nil when no preview is on.
    func current(store: AppStore) -> StreakRiskBanner? {
        guard let banner,
              store.log == startLog,
              Self.reschedules(in: store.plan).isSubset(of: startReschedules)
        else { return nil }
        return banner
    }

    /// Peak, horizon, peak, ... one per run. Nil when no preview is on.
    func scene(store: AppStore) -> RiskScene? {
        guard current(store: store) != nil else { return nil }
        return runs % 2 == 1 ? .peak : .horizon
    }

    private static func reschedules(in plan: MorningPlan) -> Set<UUID> {
        Set(plan.oneOffAlarms.filter { $0.kind == .reschedule }.map(\.id))
    }
}
#endif
