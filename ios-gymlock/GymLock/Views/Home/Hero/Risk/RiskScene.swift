import Foundation
import Observation

/// The approved warning scenes. Each exists in both card styles.
nonisolated enum RiskScene: String, CaseIterable, Sendable {
    case peak
    case horizon
}

/// Which scene the user gets: random each time they come back to the app (Rishi, 2026-12-26).
///
/// It is drawn while the app is in the background, so the card never changes in front of them, and the
/// same scene never comes more than twice in a row, so chance alone can't hide one of them.
@MainActor
@Observable
final class RiskScenePicker {
    static let shared = RiskScenePicker()
    static let storageKey = "hero.riskScene.recent.v1"

    private(set) var scene: RiskScene = .peak
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        draw()
    }

    func draw() {
        let recent = (defaults.stringArray(forKey: Self.storageKey) ?? []).compactMap(RiskScene.init(rawValue:))
        var random = SystemRandomNumberGenerator()
        scene = Self.next(after: recent, using: &random)
        defaults.set((recent + [scene]).suffix(2).map(\.rawValue), forKey: Self.storageKey)
    }

    static func next(after recent: [RiskScene], using random: inout some RandomNumberGenerator) -> RiskScene {
        let last = recent.suffix(2)
        let worn = last.count == 2 && Set(last).count == 1 ? last.last : nil
        return RiskScene.allCases.filter { $0 != worn }.randomElement(using: &random) ?? .peak
    }
}
