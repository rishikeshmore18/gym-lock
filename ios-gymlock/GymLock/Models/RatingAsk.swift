import Foundation

/// When Apple's rating pop-up may be asked for: after the first finished
/// workout, and once more a few weeks later, again after a workout.
///
/// Never in the onboarding: Apple rejects apps that ask before anyone has used
/// them (guideline 5.6.3). Apple also decides whether the pop-up shows at all.
struct RatingAsk {
    /// Days between the first and the second time.
    static let gap = 21
    static let limit = 2

    private static let key = "gymlock.rating.askedAt"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var asked: [Date] { defaults.array(forKey: Self.key) as? [Date] ?? [] }

    /// `workoutDays` are the days that counted.
    func isDue(workoutDays: [Date], now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard workoutDays.contains(where: { calendar.isDate($0, inSameDayAs: now) }) else { return false }
        let asked = self.asked
        guard asked.count < Self.limit else { return false }
        guard let last = asked.last else { return true }
        guard let next = calendar.date(byAdding: .day, value: Self.gap, to: last) else { return false }
        return now >= next
    }

    func markAsked(now: Date = Date()) { defaults.set(asked + [now], forKey: Self.key) }
}
