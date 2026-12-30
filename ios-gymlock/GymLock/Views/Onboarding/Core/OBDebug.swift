#if DEBUG
import Foundation

/// Opens the onboarding on one page with sample answers, for looking at a
/// single page on many devices. Debug builds only.
///
///     xcrun simctl launch --setenv OB_PAGE=cost booted <bundle id>
@MainActor
enum OBDebug {
    static func seedIfAsked(store: AppStore) {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["OB_PAGE"], let page = OBPage(rawValue: name) else { return }
        var answers = OnboardingAnswers()
        answers.name = environment["OB_NAME"] ?? "Alex"
        answers.life = .work
        answers.pattern = .stop
        answers.barrier = .later
        answers.why = .promise
        answers.reason = "I’d feel proud of myself again."
        let order = OBPage.allCases
        let isPastDays = (order.firstIndex(of: page) ?? 0) > (order.firstIndex(of: .days) ?? 0)
        if isPastDays { answers.days = [.monday, .wednesday, .friday] }
        if isPastDays || environment["OB_GYM"] != nil {
            store.primaryGym = GymLocation(name: "Main Street Gym", subtitle: "Main Street", latitude: 37.33, longitude: -122.03)
        }
        if (order.firstIndex(of: page) ?? 0) > (order.firstIndex(of: .apps) ?? 0) {
            UserDefaults.standard.set(["Photo feed", "Short videos", "Games"], forKey: "gymlock.onboarding.standIns")
        }
        let offer: Date? = page == .offer ? Date().addingTimeInterval(OBFlow.offerLength) : nil
        OnboardingDraft(answers: answers, page: page.rawValue, offerEndsAt: offer).save()
        opensExactly = page
    }

    /// The asked page itself, even one the app would not resume on.
    static var opensExactly: OBPage?
}
#endif
