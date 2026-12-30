import Foundation
import Testing
@testable import GymLock

/// Without a plan Home can be seen and nothing more: nothing rings, nothing
/// locks, and nobody is left with apps they cannot open.
@MainActor
struct MembershipTests {
    private func suite() -> UserDefaults {
        UserDefaults(suiteName: "membership.tests.\(UUID().uuidString)") ?? .standard
    }

    private func home(_ defaults: UserDefaults) -> AppStore {
        let store = AppStore(defaults: defaults)
        var answers = OnboardingAnswers()
        answers.name = "Alex"
        answers.days = Set(Weekday.allCases)
        OnboardingFinisher.apply(answers, to: store)
        store.stage = .home
        return store
    }

    // MARK: The record

    @Test func nobodyIsLockedOutBeforeTheAppStoreAnswered() {
        let shop = MembershipStore(defaults: suite())
        #expect(!shop.isLocked)
        #expect(shop.isOpen)
    }

    @Test func aMemberIsNeverLockedAtLaunch() {
        let defaults = suite()
        defaults.set(true, forKey: "gymlock.membership.last")
        let shop = MembershipStore(defaults: defaults)
        #expect(!shop.isLocked)
        #expect(shop.isOpen)
    }

    @Test func whoeverHadNoPlanStaysLocked() {
        let defaults = suite()
        defaults.set(false, forKey: "gymlock.membership.last")
        let shop = MembershipStore(defaults: defaults)
        #expect(shop.isLocked)
        #expect(!shop.isOpen)
    }

    @Test func leavingWithoutAPlanLocksEvenBeforeTheAnswer() {
        let defaults = suite()
        let shop = MembershipStore(defaults: defaults)
        shop.needsSetup = true
        #expect(shop.isLocked)
        #expect(MembershipStore(defaults: defaults).isLocked)
    }

    @Test func payingAfterwardsStillNeedsTheSetup() {
        let shop = MembershipStore(defaults: suite())
        shop.needsSetup = true
        shop.unlockForTesting()
        #expect(!shop.isLocked)
        #expect(!shop.isOpen)
        shop.needsSetup = false
        #expect(shop.isOpen)
    }

    // MARK: What stops

    @Test func theAlarmsGoAndComeBack() async {
        let defaults = suite()
        let alarms = RecordingAlarmScheduler()
        let coordinator = GymSessionCoordinator(
            defaults: defaults, alarms: alarms, shield: DemoShieldService(defaults: defaults)
        )
        let store = home(defaults)
        coordinator.bindStoreOnly(store)
        defer { withExtendedLifetime(store) {} }
        await coordinator.syncAlarms()
        #expect(await !alarms.scheduledSlotIDs().isEmpty)

        coordinator.setMembership(isOpen: false)
        await coordinator.syncAlarms()
        #expect(await alarms.scheduledSlotIDs().isEmpty)

        coordinator.setMembership(isOpen: true)
        await coordinator.syncAlarms()
        #expect(await !alarms.scheduledSlotIDs().isEmpty)
    }

    @Test func theNightLockOpensAndStaysOpen() {
        let defaults = suite()
        let shield = DemoShieldService(defaults: defaults)
        shield.setDemoSelection(count: 3)
        shield.apply(until: Date().addingTimeInterval(3600), sessionID: nil, owner: .windDown)
        let coordinator = GymSessionCoordinator(defaults: defaults, alarms: RecordingAlarmScheduler(), shield: shield)
        let store = home(defaults)
        coordinator.bindStoreOnly(store)
        defer { withExtendedLifetime(store) {} }

        coordinator.setMembership(isOpen: false)
        #expect(!shield.isShielded)
        coordinator.reconcileWindDown()
        #expect(!shield.isShielded)
        #expect(!coordinator.windDown.isActive)
    }

    @Test func noMorningBeginsWithoutAPlan() {
        let defaults = suite()
        let coordinator = GymSessionCoordinator(
            defaults: defaults, alarms: RecordingAlarmScheduler(), shield: DemoShieldService(defaults: defaults)
        )
        let store = home(defaults)
        coordinator.bindStoreOnly(store)
        defer { withExtendedLifetime(store) {} }
        coordinator.setMembership(isOpen: false)
        coordinator.beginSession(for: store.plan.enabledSlots.first)
        #expect(!coordinator.isSessionLive)
    }

    @Test func aRunningMorningIsFinishedFirst() {
        let defaults = suite()
        let shield = DemoShieldService(defaults: defaults)
        shield.setDemoSelection(count: 3)
        let coordinator = GymSessionCoordinator(defaults: defaults, alarms: RecordingAlarmScheduler(), shield: shield)
        let store = home(defaults)
        coordinator.bindStoreOnly(store)
        defer { withExtendedLifetime(store) {} }
        coordinator.beginSession(for: store.plan.enabledSlots.first, startsRinger: false)
        #expect(coordinator.isSessionLive)

        coordinator.setMembership(isOpen: false)
        #expect(coordinator.isSessionLive)
        #expect(!coordinator.isPaused)

        coordinator.endSession()
        #expect(coordinator.isPaused)
        #expect(!shield.isShielded)
    }

    // MARK: The page over Home

    @Test func thePageOverHomeKnowsThePlanAndSavesNoDraft() {
        OnboardingDraft.clear()
        let defaults = suite()
        let store = home(defaults)
        let shop = MembershipStore(defaults: defaults)
        let coordinator = GymSessionCoordinator(
            defaults: defaults, alarms: RecordingAlarmScheduler(), shield: DemoShieldService(defaults: defaults)
        )
        let flow = OBFlow(overHome: .price, system: OBSystem(store: store, coordinator: coordinator, defaults: defaults), shop: shop)
        #expect(flow.answers.name == "Alex")
        #expect(flow.answers.days == Set(Weekday.allCases))
        #expect(flow.answers.gymTime == store.plan.rhythm.gymByTime)
        #expect(flow.back == nil)

        flow.answers.hasPaid = true
        #expect(OnboardingDraft.load() == nil)

        var closed = false
        flow.onLeave = { closed = true }
        flow.leaveWithoutPlan()
        #expect(closed)
    }

    @Test func payingOverHomeAsksForTheSetupOnlyOnce() {
        let defaults = suite()
        let store = home(defaults)
        let shop = MembershipStore(defaults: defaults)
        let coordinator = GymSessionCoordinator(
            defaults: defaults, alarms: RecordingAlarmScheduler(), shield: DemoShieldService(defaults: defaults)
        )
        func open() -> OBFlow {
            OBFlow(overHome: .price, system: OBSystem(store: store, coordinator: coordinator, defaults: defaults), shop: shop)
        }
        shop.needsSetup = true
        let first = open()
        first.goOnPaid()
        #expect(first.page == .setup)

        shop.needsSetup = false
        let second = open()
        var isDone = false
        second.onFinish = { isDone = true }
        second.goOnPaid()
        #expect(isDone)
    }
}

/// The rating pop-up: twice at most, never before a workout.
@MainActor
struct RatingAskTests {
    private func ask() -> RatingAsk {
        RatingAsk(defaults: UserDefaults(suiteName: "rating.tests.\(UUID().uuidString)") ?? .standard)
    }

    private func day(_ offset: Int, from now: Date) -> Date { now.addingTimeInterval(Double(offset) * 86_400) }

    @Test func neverBeforeAWorkout() {
        #expect(!ask().isDue(workoutDays: []))
        let now = Date()
        #expect(!ask().isDue(workoutDays: [day(-2, from: now)], now: now))
    }

    @Test func afterTheFirstWorkoutThenOnceMoreWeeksLater() {
        let ask = ask()
        let now = Date()
        #expect(ask.isDue(workoutDays: [now], now: now))
        ask.markAsked(now: now)
        #expect(!ask.isDue(workoutDays: [now], now: now))

        let soon = day(10, from: now)
        #expect(!ask.isDue(workoutDays: [now, soon], now: soon))

        let later = day(22, from: now)
        #expect(!ask.isDue(workoutDays: [now, soon], now: later))
        #expect(ask.isDue(workoutDays: [now, soon, later], now: later))
        ask.markAsked(now: later)

        let muchLater = day(90, from: now)
        #expect(!ask.isDue(workoutDays: [muchLater], now: muchLater))
    }
}
