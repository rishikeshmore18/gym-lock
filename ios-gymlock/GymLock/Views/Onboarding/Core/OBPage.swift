import Foundation

/// Every page of the onboarding, in order.
nonisolated enum OBPage: String, CaseIterable, Sendable {
    case chains, wall
    case open, solve, name, life, pattern, miss, cost, barrier, why, deeper, reflect
    case days, bed, wake, train, sched
    case apps, demo, video, record
    case stone, visits, day, price, offer
    case setup, done

    var tone: OBTone {
        switch self {
        case .days, .sched, .apps, .offer, .done: .light
        default: .dark
        }
    }

    /// Where the content starts under the notch, in units.
    var top: CGFloat {
        switch self {
        case .miss: 8
        case .cost: 9.8
        case .bed, .wake, .train: 8.4
        case .sched, .video: 7
        case .visits: 6.4
        case .price: 4.6
        case .offer: 4.4
        case .setup: 6
        default: 9.4
        }
    }

    /// Where the dial is on this page.
    nonisolated enum Pose: Sendable {
        /// Out of sight.
        case hidden
        /// Hanging over the headline, turning with every answer.
        case hang
        /// Around the three tiles that explain the app.
        case around
        /// In the middle, for the missed days.
        case missed
        /// As large as the page, for the three times.
        case big
        /// Inside the Alarm page card.
        case card
        /// The ring of 66 visits around the logo.
        case visits
        /// The same ring, small, over the price.
        case emblem
    }

    var pose: Pose {
        switch self {
        case .chains, .wall, .open, .reflect, .record, .stone, .offer: .hidden
        case .solve: .around
        case .miss: .missed
        case .bed, .wake, .train: .big
        case .sched: .card
        case .visits, .done: .visits
        case .price: .emblem
        default: .hang
        }
    }

    /// How full the hanging dial is, 0 to 1.
    var progress: Double {
        switch self {
        case .name: 0.05
        case .life: 0.12
        case .pattern: 0.19
        case .miss: 0.26
        case .cost: 0.32
        case .barrier: 0.38
        case .why: 0.45
        case .deeper: 0.52
        case .reflect: 0.58
        case .days: 0.64
        case .apps: 0.8
        case .demo: 0.86
        case .video: 0.92
        case .setup: 1
        default: 0.5
        }
    }

    /// Seconds the button waits the first time, so the page is seen before it
    /// is left. Nil where the user is free to go, which includes every page
    /// with a price on it.
    var wait: Double? {
        switch self {
        case .solve: 4.9
        case .cost: 3.4
        case .reflect: 2.3
        case .sched: 4.9
        case .apps: 3.6
        case .visits: 3
        case .day: 7.4
        default: nil
        }
    }

    /// The page opens out of the dial instead of the button.
    var opensFromDial: Bool { self == .sched }

    /// Pages that are full-screen films with nothing of the stage on top.
    var isFilm: Bool { self == .chains || self == .wall }

    /// Where a closed and reopened app starts again. A film, a camera or a
    /// page that needs the one before it is never the first thing seen.
    var resumePoint: OBPage {
        switch self {
        case .chains, .wall, .open: .chains
        case .record: .video
        case .stone: .video
        case .done: .setup
        default: self
        }
    }
}
