import CoreGraphics
import Foundation
import Testing
@testable import GymLock

/// What the new onboarding promises: the answers become the plan exactly as
/// given, and nobody can leave it with a plan FLOW does not allow.
@MainActor
struct OnboardingTests {
    private func answers(bed: Int = 1350, wake: Int = 375, gym: Int = 435) -> OnboardingAnswers {
        var answers = OnboardingAnswers()
        answers.name = " Alex "
        answers.days = [.monday, .tuesday, .saturday]
        answers.bed = bed
        answers.wake = wake
        answers.gym = gym
        answers.barrier = .snooze
        answers.reason = "I’d feel proud of myself again."
        return answers
    }

    private func store() -> AppStore {
        let name = "onboarding.tests.\(UUID().uuidString)"
        return AppStore(defaults: UserDefaults(suiteName: name) ?? .standard)
    }

    @Test func theDaysAreTheDaysTheyTapped() {
        let store = store()
        OnboardingFinisher.apply(answers(), to: store)
        #expect(store.plan.slots.count == 1)
        #expect(store.plan.slots.first?.days == [.monday, .tuesday, .saturday])
        #expect(store.schedule.trainingDays == [.monday, .tuesday, .saturday])
        #expect(store.plannedGymDays == [.monday, .tuesday, .saturday])
        #expect(store.userName == "Alex")
    }

    @Test func aGymTimeSoonAfterWakingUsesOneAlarm() {
        let store = store()
        OnboardingFinisher.apply(answers(), to: store)
        #expect(store.plan.rhythm.flowMode == .wakeAndGo)
        #expect(store.plan.slots.first?.alarmTime == TimeOfDay(hour: 6, minute: 15))
        #expect(store.plan.rhythm.timeToGymMinutes == 60)
        #expect(store.plan.rhythm.gymByTime == TimeOfDay(hour: 7, minute: 15))
        #expect(store.plan.rhythm.hasBeenSet)
        #expect(store.plan.hasBeenReviewed)
    }

    @Test func aGymTimeLaterInTheDayGetsItsOwnAlarm() {
        let store = store()
        OnboardingFinisher.apply(answers(gym: 1080), to: store)
        #expect(store.plan.rhythm.flowMode != .wakeAndGo)
        #expect(store.plan.rhythm.gymByTime == TimeOfDay(hour: 18, minute: 0))
        #expect(store.plan.slots.first?.alarmTime == store.plan.rhythm.lockAlarmTime)
        #expect(store.plan.slots.first?.alarmTime != TimeOfDay(hour: 6, minute: 15))
    }

    @Test func aProfileFromBeforeTheNewQuestionsStillOpens() throws {
        let data = try JSONEncoder().encode(OnboardingProfile.default)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["reasonToGo"] = nil
        json["why"] = nil
        json["life"] = nil
        let old = try JSONDecoder().decode(OnboardingProfile.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.reasonToGo == nil)
        #expect(old.life == nil)
    }

    @Test func closingTheAppKeepsThePageAndTheAnswers() throws {
        let defaults = try #require(UserDefaults(suiteName: "onboarding.draft.\(UUID().uuidString)"))
        OnboardingDraft(answers: answers(), page: "wake", offerEndsAt: nil).save(defaults)
        #expect(OnboardingDraft.load(defaults)?.answers == answers())
        #expect(OnboardingDraft.load(defaults)?.page == "wake")
        OnboardingDraft.clear(defaults)
        #expect(OnboardingDraft.load(defaults) == nil)
    }

    @Test func everyPageCanBeResumed() {
        for page in OBPage.allCases {
            #expect(page.resumePoint.resumePoint == page.resumePoint, "\(page)")
            #expect(page.resumePoint != .record && page.resumePoint != .stone && page.resumePoint != .done)
        }
    }

    @Test func sixtySixVisitsAreAllGymDays() {
        let dates = answers().visitDates(66)
        #expect(dates.count == 66)
        let weekdays = Set(dates.map { Calendar.current.component(.weekday, from: $0) })
        #expect(weekdays == [2, 3, 7])
        #expect(dates == dates.sorted())
    }

    @Test func daysAreSaidInFewWords() {
        var some = OnboardingAnswers()
        some.days = Set(Weekday.allCases)
        #expect(some.daysText == "Every day")
        some.days = [.monday, .tuesday, .wednesday, .thursday]
        #expect(some.daysText == "Mon to Thu")
        some.days = [.monday, .wednesday, .friday]
        #expect(some.daysText == "Mon, Wed, Fri")
        some.days = Set(Weekday.allCases).subtracting([.wednesday])
        #expect(some.daysText == "Every day but Wed")
    }

    // MARK: The Alarm page's dial

    @Test(arguments: [OBAlarmGrab.bed, .wake, .night, .gymStart, .gym, .gymEnd])
    func noDragBreaksTheRules(_ grab: OBAlarmGrab) {
        let base = OBAlarmTimes(bed: 1350, wake: 1815, gym: 1875, session: 60)
        for delta in stride(from: -900, through: 900, by: 5) {
            let times = OBAlarmDialRules.apply(grab, delta: delta, base: base, pushed: 0).times
            #expect(times.wake - times.bed >= 300, "\(grab) \(delta)")
            #expect(times.gym - times.wake >= 10, "\(grab) \(delta)")
            #expect((15...240).contains(times.session), "\(grab) \(delta)")
            #expect(times.gym + times.session + 30 <= times.bed + 1440, "\(grab) \(delta)")
        }
    }

    // MARK: The same page on every device

    @Test(arguments: [
        (CGSize(width: 375, height: 667), 20.0, 0.0), (CGSize(width: 393, height: 852), 59.0, 34.0),
        (CGSize(width: 440, height: 956), 62.0, 34.0), (CGSize(width: 834, height: 1210), 24.0, 20.0),
        (CGSize(width: 1210, height: 834), 24.0, 20.0),
    ])
    func theDesignFitsWhole(size: CGSize, top: Double, bottom: Double) {
        let metrics = OBMetrics(size: size, safeTop: top, safeBottom: bottom)
        #expect(metrics.r(OBMetrics.designWidth) <= size.width + 0.01)
        #expect(metrics.r(OBMetrics.designHeight) <= size.height - top - bottom + 0.01)
    }

    @Test func linesAreBalancedAndNeverTooWide() {
        let widths: [CGFloat] = [40, 60, 50, 70, 30, 45]
        let lines = OBWords.breakLines(widths: widths, forced: widths.map { _ in false }, space: 10, available: 200, isBalanced: true)
        #expect(lines.flatMap { Array($0) } == Array(widths.indices))
        for line in lines {
            let width = line.reduce(CGFloat(0)) { $0 + widths[$1] } + CGFloat(line.count - 1) * 10
            #expect(width <= 200)
        }
    }
}
