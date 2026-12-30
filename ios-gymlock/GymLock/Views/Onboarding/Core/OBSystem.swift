import AVFoundation
import CoreLocation
import FamilyControls
import ManagedSettings
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Everything the onboarding asks iPhone for, with the real answers.
///
/// Each question is asked once, by Apple's own pop-up, right after a page that
/// says what it is for.
@Observable
@MainActor
final class OBSystem {
    enum Answer: Equatable { case unasked, on, partly, off }

    enum Step: String, CaseIterable, Identifiable {
        case screenTime, alarms, location, reminders, health
        var id: String { rawValue }
        /// GymLock cannot do its job without these.
        var isNeeded: Bool { self != .reminders && self != .health }
    }

    @ObservationIgnored let store: AppStore
    @ObservationIgnored let coordinator: GymSessionCoordinator

    private(set) var answers: [Step: Answer] = [:]
    /// Apple's app picker, or its stand-in on a simulator.
    var isPickingApps = false
    var selection = FamilyActivitySelection()
    /// Simulator only: which stand-in apps were ticked.
    var standIns: Set<String> = []
    private(set) var gym: GymLocation?
    private(set) var isAsking = false

    @ObservationIgnored private let defaults: UserDefaults
    private static let askedKey = "gymlock.onboarding.asked"

    init(store: AppStore, coordinator: GymSessionCoordinator, defaults: UserDefaults = .standard) {
        self.store = store
        self.coordinator = coordinator
        self.defaults = defaults
        gym = store.primaryGym
        if let real = coordinator.shield as? FamilyControlsShieldService { selection = real.selection }
        standIns = Set(defaults.stringArray(forKey: "gymlock.onboarding.standIns") ?? [])
        Task { await refresh() }
    }

    subscript(_ step: Step) -> Answer { answers[step] ?? .unasked }

    /// The questions that exist on this device.
    var steps: [Step] {
        Step.allCases.filter { $0 != .health || coordinator.health.availability != .unavailable }
    }

    /// The next one still to ask, in order.
    var nextStep: Step? { steps.first { self[$0] == .unasked } }
    var areNeededOn: Bool { steps.allSatisfy { !$0.isNeeded || self[$0] == .on } }
    /// Whether the alarm is a system alarm that rings through silent mode.
    var ringsOnSilent: Bool { coordinator.alarmCapability == .systemAlarm }

    // MARK: Asking

    private var asked: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.askedKey) ?? []) }
        set { defaults.set(Array(newValue), forKey: Self.askedKey) }
    }

    func refresh() async {
        coordinator.shield.refreshAuthorization()
        coordinator.arrival.refreshAvailability()
        coordinator.health.refreshAvailability()

        // A question that was asked and still has no answer counts as off. iOS
        // can close one without an answer, and setup must never wait for it.
        let asked = self.asked
        func unanswered(_ step: Step) -> Answer { asked.contains(step.rawValue) ? .off : .unasked }

        var next: [Step: Answer] = [:]
        switch coordinator.shield.authorization {
        case .approved: next[.screenTime] = .on
        default: next[.screenTime] = unanswered(.screenTime)
        }
        switch await coordinator.alarmAuthorization() {
        case .authorized: next[.alarms] = .on
        case .denied: next[.alarms] = .off
        case .notDetermined: next[.alarms] = unanswered(.alarms)
        }
        switch coordinator.arrival.availability {
        case .ready: next[.location] = .on
        case .whenInUseOnly: next[.location] = asked.contains("always") ? .partly : .unasked
        case .denied, .unsupported: next[.location] = .off
        case .unknown: next[.location] = unanswered(.location)
        }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: next[.reminders] = unanswered(.reminders)
        case .denied: next[.reminders] = .off
        default: next[.reminders] = .on
        }
        next[.health] = asked.contains("health") || coordinator.health.availability == .authorized ? .on : .unasked
        if next != answers { answers = next }
    }

    /// Asks one question and waits for the answer.
    func ask(_ step: Step) async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        switch step {
        case .screenTime:
            await coordinator.shield.requestAuthorization()
        case .alarms:
            await coordinator.requestAlarmAuthorization()
        case .location:
            if coordinator.arrival.availability == .unknown { await askWhileUsing() }
            if coordinator.arrival.availability == .whenInUseOnly {
                asked.insert("always")
                coordinator.arrival.requestAlways()
                await popUpToClose()
            }
        case .reminders:
            _ = await MorningNotifier().requestAuthorizationIfNeeded()
        case .health:
            await coordinator.requestHealthAuthorization()
        }
        asked.insert(step.rawValue)
        await refresh()
    }

    /// Screen Time was turned down while picking apps. The setup page asks
    /// once more, now that the user knows what it is for.
    func askForScreenTimeAgain() {
        guard self[.screenTime] == .off, !asked.contains("screenTimeTwice") else { return }
        asked.insert("screenTimeTwice")
        asked.remove("screenTime")
        answers[.screenTime] = .unasked
    }

    /// The first half of location, asked on the gym page.
    var needsLocationQuestion: Bool { coordinator.arrival.availability == .unknown }

    func askWhileUsing() async {
        coordinator.arrival.refreshAvailability()
        guard coordinator.arrival.availability == .unknown else { return }
        coordinator.arrival.requestWhenInUse()
        await popUpToClose()
        coordinator.arrival.refreshAvailability()
    }

    /// Apple's location question has no completion handler. The app is not
    /// active while a pop-up is up, so its return is the answer.
    private func popUpToClose() async {
        try? await Task.sleep(for: .seconds(0.6))
        while UIApplication.shared.applicationState != .active, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(120))
        }
        try? await Task.sleep(for: .milliseconds(200))
        coordinator.arrival.refreshAvailability()
    }

    /// Camera and microphone. A silent message is still a message, so only the
    /// camera decides.
    func askForCamera() async -> Bool {
        let camera = await AVCaptureDevice.requestAccess(for: .video)
        if camera { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        return camera
    }

    // MARK: Apps

    /// Screen Time first, if it was never asked, then Apple's picker.
    func chooseApps() async {
        if self[.screenTime] != .on { await ask(.screenTime) }
        guard self[.screenTime] == .on else { return }
        isPickingApps = true
    }

    var isDemoShield: Bool { !coordinator.shieldCapability.isReal }

    /// Saves what was picked. Called when the picker closes.
    func saveApps() {
        if let real = coordinator.shield as? FamilyControlsShieldService {
            real.updateSelection(selection)
        } else if let demo = coordinator.shield as? DemoShieldService {
            demo.setDemoSelection(count: standIns.count)
            defaults.set(Array(standIns), forKey: "gymlock.onboarding.standIns")
        }
        store.hasConfiguredBlockedApps = hasApps
    }

    var apps: [OBChosenApp] {
        if isDemoShield {
            return OBStandInApp.all.filter { standIns.contains($0.name) }.map(OBChosenApp.standIn)
        }
        return selection.applicationTokens.map(OBChosenApp.app)
            + selection.categoryTokens.map(OBChosenApp.category)
            + selection.webDomainTokens.map(OBChosenApp.site)
    }

    var hasApps: Bool { !apps.isEmpty }

    /// "1 app", "5 apps", or nil when whole categories were picked, because
    /// then nobody knows the number.
    var appCount: Int? {
        let count = apps.count
        if !isDemoShield, !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty { return nil }
        return count == 0 ? nil : count
    }

    /// "3 apps wait until you arrive."
    var waitingText: String {
        guard let appCount else { return "Your apps wait until you arrive" }
        return appCount == 1 ? "1 app waits until you arrive" : "\(appCount) apps wait until you arrive"
    }

    // MARK: Gym

    func save(gym new: GymLocation) {
        gym = new
        store.primaryGym = new
        coordinator.armArrivalIfPossible()
    }
}

/// One thing the user chose to lock.
enum OBChosenApp: Hashable, Identifiable {
    case app(ApplicationToken)
    case category(ActivityCategoryToken)
    case site(WebDomainToken)
    case standIn(OBStandInApp)

    var id: Self { self }
}
