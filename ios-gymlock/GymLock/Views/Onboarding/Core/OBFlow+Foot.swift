import StoreKit
import SwiftUI
import UIKit

/// The button of every page, in one place: what it says, when it may be
/// pressed, and where it leads.
extension OBFlow {
    static let termsURL = URL(string: "https://rork.app/terms")
    static let privacyURL = URL(string: "https://rork.app/privacy")

    var foot: OBFoot? {
        switch page {
        case .chains, .wall, .life, .pattern, .barrier, .why, .done:
            return nil

        case .open:
            guard !isPassingWall else { return nil }
            return OBFoot(title: "Let’s begin") { self.go(.solve) }

        case .solve:
            return OBFoot(title: "Make it mine") { self.go(.name) }

        case .name:
            guard !isPlayingText else { return nil }
            return OBFoot(title: "Next", isEnabled: !answers.trimmedName.isEmpty) { self.send(.greet) }

        case .miss:
            return OBFoot(title: "That’s about right") { self.go(.cost) }

        case .cost:
            return OBFoot(title: "Take them back") { self.send(.takeBack) }

        case .deeper:
            guard !isPlayingText else { return nil }
            return OBFoot(title: "That’s it", isEnabled: Self.isReason(answers.reason)) { self.send(.tell) }

        case .reflect:
            return OBFoot(title: "Save my reason") { self.send(.saveReason) }

        case .days:
            return daysFoot

        case .bed:
            return OBFoot(title: "Set bedtime") { self.go(.wake) }
        case .wake:
            return OBFoot(title: "Set wake-up") { self.go(.train) }
        case .train:
            return OBFoot(title: "Set gym time") { self.go(.sched) }
        case .sched:
            return OBFoot(title: "Looks right") { self.go(.apps) }

        case .apps:
            return appsFoot

        case .demo:
            return OBFoot(title: "That’s my commitment", isEnabled: answers.hasTriedLock) { self.go(.video) }

        case .video:
            let has = system.store.profile.day0Media?.kind == .video
            return OBFoot(
                title: has ? "Record it again" : "Record a 30-second message",
                secondary: [.init(title: has ? "Keep my message" : "Not now") { self.go(.stone) }]
            ) { self.openCamera() }

        case .record:
            if recorder == .problem || recorder == .denied {
                let isDenied = recorder == .denied
                return OBFoot(
                    title: isDenied ? "Open Settings" : "Try again",
                    secondary: [.init(title: "Go on without it") { self.go(.stone) }]
                ) {
                    if isDenied { self.openSettings() } else { self.send(.recordAgain) }
                }
            }
            guard recorder == .review else { return nil }
            return OBFoot(
                title: "Use this video",
                secondary: [.init(title: "Record again") { self.send(.recordAgain) }]
            ) { self.send(.keepVideo) }

        case .stone:
            // Behind Apple's rating pop-up, and the way on if it never shows.
            if isWaitingForRating { return OBFoot(title: "Continue") { self.go(.visits) } }
            guard isStoneReady, !hasCommitted else { return nil }
            return OBFoot(title: "Hold to commit", isHold: true) {
                self.hasCommitted = true
                self.send(.commit)
            }

        case .visits:
            return OBFoot(title: "Take me there") { self.go(.day) }

        case .day:
            return OBFoot(title: "I want this day") { self.go(.price) }

        case .price:
            return priceFoot

        case .offer:
            return offerFoot

        case .setup:
            return setupFoot
        }
    }

    static func isReason(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }

    // MARK: Gym days

    var isGymAnswered: Bool { system.gym != nil || answers.addsGymLater }

    private var daysFoot: OBFoot {
        guard isGymAnswered else {
            return OBFoot(
                title: "Find my gym",
                secondary: [.init(title: "I’ll do it later") { self.answers.addsGymLater = true }]
            ) { self.isSheetOpen = true }
        }
        let count = answers.days.count
        let minimum = StreakPolicy.minimumGymDays
        return OBFoot(
            title: count >= minimum ? "Save my days" : count > 0 ? "Pick \(minimum - count) more" : "Pick at least \(minimum) days",
            isEnabled: count >= minimum,
            secondary: count > 0 ? [] : [.init(title: "Not sure? Use Mon, Wed, Fri") { self.send(.useThreeDays) }]
        ) { self.go(.bed) }
    }

    // MARK: Apps

    private var appsFoot: OBFoot {
        if system.hasApps { return OBFoot(title: "See it work") { self.go(.demo) } }
        let answer = system[.screenTime]
        return OBFoot(
            title: answer == .off ? "Open Settings" : "Choose apps to lock",
            isBusy: system.isAsking,
            note: answer == .unasked ? "iPhone asks for Screen Time first. GymLock needs it to lock apps." : "",
            secondary: answer == .unasked ? [] : [.init(title: "Do this later") { self.go(.demo) }]
        ) {
            if answer == .off { self.openSettings() } else { Task { await self.system.chooseApps() } }
        }
    }

    // MARK: Video

    private func openCamera() {
        Task {
            if await system.askForCamera() {
                go(.record)
            } else {
                show("Camera is off. Turn it on in Settings, or go on without it.")
            }
        }
    }

    // MARK: Price

    private var links: [OBFoot.Link] {
        [
            .init(title: "Terms") { self.open(Self.termsURL) },
            .init(title: "Privacy") { self.open(Self.privacyURL) },
        ]
    }

    private var priceFoot: OBFoot {
        if shop.isEntitled {
            return OBFoot(title: "Continue") { self.send(.paid) }
        }
        let notNow = OBFoot.Link(title: "Not now") { self.declinePrice() }
        let restore = OBFoot.Link(title: "Restore") { self.restore() }
        guard let product = shop.yearly else {
            // No price, no purchase: the App Store has not answered. A test
            // build has nothing to restore, but it can go on as if paid.
            let second = MembershipStore.isTestBuild
                ? OBFoot.Link(title: "Test unlock") {
                    self.shop.unlockForTesting()
                    self.send(.paid)
                }
                : restore
            let isLoading = shop.state == .loading || shop.state == .idle
            return OBFoot(
                title: "Try again",
                isBusy: isLoading,
                note: isLoading ? "" : "The App Store did not answer. Check your connection.\n" + Self.offWithoutPlan,
                secondary: [notNow, second] + links
            ) { Task { await self.shop.load() } }
        }
        return OBFoot(
            title: "Choose annual plan",
            isBusy: shop.isBusy,
            note: "Renews yearly at \(product.displayPrice) until you cancel in the App Store.\n" + Self.offWithoutPlan,
            secondary: [notNow, restore] + links
        ) { self.buy(product) }
    }

    /// Nobody may count on an alarm that will not ring.
    private static let offWithoutPlan = "Alarms and app locks stay off until you subscribe."

    /// The one-time price if it was never shown, then Home.
    private func declinePrice() {
        guard shop.yearly != nil, shop.offer != nil, !OneTimeOffer.wasShown else {
            leaveWithoutPlan()
            return
        }
        OneTimeOffer.markShown()
        offerEndsAt = Date().addingTimeInterval(OBFlow.offerLength)
        go(.offer)
    }

    static let offerLength: TimeInterval = 300

    private var offerFoot: OBFoot? {
        guard let product = shop.offer else { return nil }
        return OBFoot(
            title: "Choose this offer",
            isBusy: shop.isBusy,
            note: "Renews yearly at \(product.displayPrice) until you cancel in the App Store.",
            secondary: [OBFoot.Link(title: "No thanks") { self.leaveWithoutPlan() }] + links
        ) { self.buy(product) }
    }

    /// The lower price is gone: the time is up.
    func endOffer(message: String) {
        guard page == .offer else { return }
        offerEndsAt = nil
        go(.price, direction: -1)
        show(message)
    }

    private func buy(_ product: Product) {
        Task {
            switch await shop.buy(product) {
            case .bought: send(.paid)
            case .cancelled: break
            case .pending: show("Waiting for approval. We’ll open it when it’s confirmed.")
            case .failed: show("The App Store could not finish that. Please try again.")
            }
        }
    }

    private func restore() {
        Task {
            if await shop.restore() { send(.paid) } else { show("No earlier purchase found.") }
        }
    }

    // MARK: Setup

    private var setupFoot: OBFoot {
        if let step = system.nextStep {
            return OBFoot(title: "Continue", isBusy: system.isAsking) {
                Task {
                    await self.system.ask(step)
                    self.system[step] == .on ? OBFeedback.success() : OBFeedback.tap()
                    if step == .screenTime, self.system[.screenTime] == .on, !self.system.hasApps {
                        self.system.isPickingApps = true
                    }
                }
            }
        }
        var secondary: [OBFoot.Link] = []
        if system.gym == nil { secondary.append(.init(title: "Add my gym now") { self.isSheetOpen = true }) }
        if !system.areNeededOn { secondary.append(.init(title: "Open Settings") { self.openSettings() }) }
        let day = answers.nextDayName()
        return OBFoot(
            title: "Finish setup",
            note: !system.areNeededOn
                ? "Something GymLock needs is still off. You can turn it on in Settings."
                : system.gym == nil
                    ? "Add your gym before \(day == "Today" || day == "Tomorrow" ? day.lowercased() : day), so your apps can unlock there."
                    : "",
            secondary: secondary
        ) { self.go(.done) }
    }

    func openSettings() { open(URL(string: UIApplication.openSettingsURLString)) }

    private func open(_ url: URL?) {
        guard let url else { return }
        UIApplication.shared.open(url)
    }
}
