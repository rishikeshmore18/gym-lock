import Foundation

/// Everything a new user tells GymLock, and how far they got.
///
/// Saved after every step, so closing the app, a call, or a phone that runs
/// out of battery brings them back to the same page with the same answers.
struct OnboardingAnswers: Codable, Equatable {
    enum Life: String, Codable, CaseIterable { case work, study, vary, family, other }
    enum Pattern: String, Codable, CaseIterable { case stop, putOff, begin, routine }
    enum Barrier: String, Codable, CaseIterable { case later, tired, snooze, scroll, other }
    enum Why: String, Codable, CaseIterable { case promise, strong, health, confidence, time }

    var name = ""
    var life: Life?
    var pattern: Pattern?
    var barrier: Barrier?
    var why: Why?
    /// Their reason, in their own words.
    var reason = ""
    /// Gym days they miss in a normal week, 1 to 6. A guess they make.
    var missedDays = 2

    /// Gym days, Monday first.
    var days: Set<Weekday> = []
    /// They chose to add the gym later.
    var addsGymLater = false

    /// Minutes after midnight.
    var bed = 1350
    var wake = 375
    var gym = 435
    /// Length of the workout in minutes.
    var session = 60
    /// They moved the gym time themselves, so it no longer follows the
    /// wake-up time.
    var hasPlacedGym = false

    /// The lock demo was finished once.
    var hasTriedLock = false
    /// Apple's rating pop-up was asked for once.
    var hasAskedForRating = false
    /// A plan was bought or restored.
    var hasPaid = false

    // MARK: Derived

    static let minimumSleep = 300
    static let maximumSleep = 720

    /// Minutes of sleep, across midnight.
    var sleep: Int {
        let raw = (wake - bed + 1440) % 1440
        return raw == 0 ? 1440 : raw
    }

    /// Minutes from waking to the gym.
    var gap: Int { (gym - wake + 1440) % 1440 }
    /// FLOW, Step 0: up to 2 hours is Wake & Go.
    var isWakeAndGo: Bool { gap <= 120 }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var bedtime: TimeOfDay { Self.time(bed) }
    var wakeTime: TimeOfDay { Self.time(wake) }
    var gymTime: TimeOfDay { Self.time(gym) }
    var doneTime: TimeOfDay { Self.time(gym + session) }

    static func time(_ minutes: Int) -> TimeOfDay {
        let wrapped = ((minutes % 1440) + 1440) % 1440
        return TimeOfDay(hour: wrapped / 60, minute: wrapped % 60)
    }

    /// Gym days in week order.
    var orderedDays: [Weekday] { Weekday.allCases.filter { days.contains($0) } }

    /// The gym days ahead, soonest first. Today counts only while there is
    /// still an hour before the gym.
    func visitDates(_ count: Int, from now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        guard !days.isEmpty else { return [] }
        var found: [Date] = []
        let today = calendar.startOfDay(for: now)
        let minutesNow = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        var offset = 0
        while found.count < count, offset < 900 {
            defer { offset += 1 }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let weekday = Weekday(rawValue: calendar.component(.weekday, from: day)),
                  days.contains(weekday),
                  offset > 0 || gym > minutesNow + 60
            else { continue }
            found.append(day)
        }
        return found
    }

    /// "Today", "Tomorrow" or the weekday of the first visit.
    func nextDayName(from now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let day = visitDates(1, from: now, calendar: calendar).first else { return "Tomorrow" }
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide))
    }
}

// MARK: - Saving

/// The unfinished onboarding on disk.
struct OnboardingDraft: Codable, Equatable {
    var answers: OnboardingAnswers
    var page: String
    /// When the one-time offer ends. Nil until it is shown.
    var offerEndsAt: Date?

    private static let key = "gymlock.onboarding.draft"

    static func load(_ defaults: UserDefaults = .standard) -> OnboardingDraft? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(OnboardingDraft.self, from: data)
    }

    func save(_ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
