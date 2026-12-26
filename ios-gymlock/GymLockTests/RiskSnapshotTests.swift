import SwiftUI
import Testing
import UIKit
@testable import GymLock

@MainActor
struct RiskSnapshotTests {
    private func risk(_ n: Int, _ weeks: Int, last: Bool, freeze: Bool, home: Int) -> StreakRiskBanner {
        StreakRiskBanner(line: "x", freezeLine: nil, homeWorkoutsLeft: home, needed: n, streakWeeks: weeks, isLastDay: last, holdsFreeze: freeze, isReachable: true)
    }

    @Test func snapshots() async throws {
        let dir = ProcessInfo.processInfo.environment["SNAP_DIR"] ?? NSTemporaryDirectory()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for style in HeroCardStyle.allCases {
            for (w, wait, r) in [(339.0, 3.2, risk(2, 6, last: false, freeze: true, home: 2)), (357.0, 0.95, risk(2, 6, last: false, freeze: false, home: 2)), (366.0, 3.2, risk(1, 127, last: true, freeze: false, home: 1)), (404.0, 3.9, risk(3, 12, last: false, freeze: false, home: 0)), (560.0, 3.2, risk(2, 6, last: false, freeze: false, home: 3))] {
                HeroRotationStore.shared.forgetRiskHaptics()
                let view = VStack(spacing: 10) {
                    StreakRiskCard(risk: r, style: style, dayKey: "2026-12-24", isVisible: true)
                        .frame(width: w, height: w * 0.488)
                    StreakRiskActionRow(actions: StreakRiskActions(risk: r, choices: [.init(day: Date(), label: "later today", isLaterToday: true)]), onReschedule: {}, onHomeWorkout: {})
                        .frame(width: w)
                }
                .padding(20)
                .background(Theme.canvas)
                .environment(\.scenePhase, .active)
                let host = UIHostingController(rootView: ScrollView { view })
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: w + 40, height: w * 0.488 + 180)
                window.windowLevel = .alert + 1
                window.rootViewController = host
                window.isHidden = false
                try await Task.sleep(for: .seconds(wait))
                let f = UIGraphicsImageRendererFormat(); f.scale = 2
                let img = UIGraphicsImageRenderer(bounds: window.bounds, format: f).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
                try img.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(style.rawValue)-\(Int(w)).png"))
                window.isHidden = true
            }
        }
    }

    @Test func frameCost() throws {
        let layers = RiskPeakPainter.paint(pixelWidth: 1071), tone = RiskToneLayers.paint(pixelWidth: 1071)
        let s = CFAbsoluteTimeGetCurrent(); _ = RiskPeakPainter.paint(pixelWidth: 1071)
        print("PERF paint ms", (CFAbsoluteTimeGetCurrent() - s) * 1000, layers != nil, tone != nil)
    }
}
