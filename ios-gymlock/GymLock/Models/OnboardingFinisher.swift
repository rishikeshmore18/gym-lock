import Foundation

/// Turns the onboarding answers into the plan the app runs on.
///
/// Every value is the user's own. Nothing is spread, guessed or rounded: the
/// days are the days they tapped, the times are the times they set.
enum OnboardingFinisher {
    static func apply(_ answers: OnboardingAnswers, to store: AppStore) {
        store.userName = answers.trimmedName
        store.profile = profile(from: answers, base: store.profile)

        var schedule = store.schedule
        schedule.trainingDays = answers.days
        schedule.gymTime = answers.gymTime
        schedule.bedtime = answers.bedtime
        store.schedule = schedule

        store.plan = plan(from: answers, base: store.plan)
    }

    static func rhythm(from answers: OnboardingAnswers, base: MorningRhythm) -> MorningRhythm {
        var rhythm = base
        rhythm.bedtime = answers.bedtime
        rhythm.wakeTime = answers.wakeTime
        rhythm.gymTime = answers.gymTime
        rhythm.gymSessionMinutes = min(max(answers.session, MorningRhythm.sessionRange.lowerBound), MorningRhythm.sessionRange.upperBound)
        // FLOW, Step 0. Up to 2 hours after waking the wake-up alarm is also
        // the gym alarm, and Time to Gym is that gap. Later than that, a
        // second alarm says when to go, on the default Time to Gym.
        rhythm.timeToGymMinutes = answers.isWakeAndGo
            ? rhythm.currentTimeToGymMinutes
            : MorningRhythm.default.timeToGymMinutes
        rhythm.hasBeenSet = true
        return rhythm
    }

    static func plan(from answers: OnboardingAnswers, base: MorningPlan) -> MorningPlan {
        var plan = base
        plan.rhythm = rhythm(from: answers, base: base.rhythm)
        plan.pendingBedtime = nil
        plan.slots = [AlarmSlot(days: answers.days, alarmTime: plan.rhythm.lockAlarmTime)]
        plan.needsWakeTimeAnswer = false
        // The three clocks and the Alarm page were the review.
        plan.hasBeenReviewed = true
        return plan
    }

    static func profile(from answers: OnboardingAnswers, base: OnboardingProfile) -> OnboardingProfile {
        var profile = base
        profile.targetWorkoutsPerWeek = answers.days.count
        profile.currentWorkoutsPerWeek = max(0, answers.days.count - (answers.pattern == .begin ? answers.days.count : answers.missedDays))
        profile.failureTime = answers.gymTime
        profile.bedtime = answers.bedtime
        profile.wakeTime = answers.wakeTime
        profile.failureReasons = answers.barrier.map { [reason($0)] } ?? []
        profile.reasonToGo = answers.reason
        profile.why = answers.why
        profile.life = answers.life
        profile.hasActivated = true
        return profile
    }

    private static func reason(_ barrier: OnboardingAnswers.Barrier) -> FailureReason {
        switch barrier {
        case .later: .laterToday
        case .tired: .exhausted
        case .snooze: .snooze
        case .scroll: .scrolling
        case .other: .somethingElse
        }
    }
}

extension OnboardingAnswers {
    /// The plan they already have, read back for the pages over Home.
    init(plan store: AppStore) {
        self.init()
        let rhythm = store.plan.rhythm
        name = store.userName
        days = store.schedule.trainingDays
        bed = rhythm.bedtime.minutesFromMidnight
        wake = rhythm.wakeTime.minutesFromMidnight
        gym = rhythm.gymByTime.minutesFromMidnight
        session = rhythm.gymSessionMinutes
        reason = store.profile.reasonToGo ?? ""
        why = store.profile.why
        life = store.profile.life
        hasPlacedGym = true
        hasTriedLock = true
    }
}
