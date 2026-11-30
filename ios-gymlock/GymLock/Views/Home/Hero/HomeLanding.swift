import SwiftUI
import UIKit

/// The way out of the can't today screen after "skip" or "set alarm" (Rishi, 2026-11-29), and
/// out of the trip page after a verified arrival (Rishi, 2026-11-30; there is no arrival screen).
///
/// The screen's last frame is captured, the morning cover goes away without its slide, and the
/// captured frame folds into the Home hero card: it shrinks onto the card's frame, its corners round
/// to the card's 24 pt, Home comes up from slightly dimmed behind it, and it fades into the card's
/// new face. A light tap when it lands. Reduce Motion: a plain 0.3 s cross-fade.
/// Approved prototype: docs/prototypes/skip-to-home.html.
@Observable
@MainActor
final class HomeLanding {
    static let shared = HomeLanding()

    /// The last morning screen as it looked. Nil when nothing is landing.
    private(set) var snapshot: UIImage?
    /// Bumped for every landing, so the host restarts even if one is still running.
    private(set) var serial = 0

    /// Captures the screen as it is now. Call it before the morning ends.
    func capture() {
        guard let window = Self.keyWindow() else { return }
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.traitCollection.displayScale
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        snapshot = image
        serial += 1
    }

    func finish() {
        snapshot = nil
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}

/// Sits above the tabs and the tab bar, like the done flow, so the frame can fly into the card.
struct HomeLandingHost: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var landing: HomeLanding { .shared }

    @State private var rect: CGRect = .zero
    @State private var radius: CGFloat = 0
    @State private var imageOpacity: Double = 1
    @State private var dim: Double = 0.18

    /// The fold: 0.72 s, approved over the 300 ms ceiling (UI-RULES §14).
    private static let fold: Double = 0.72
    private static let curve = Animation.timingCurve(0.32, 0.72, 0, 1, duration: fold)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let shot = landing.snapshot {
                    Color.black
                        .opacity(dim)
                        .allowsHitTesting(false)
                    Image(uiImage: shot)
                        .resizable()
                        .scaledToFill()
                        .frame(width: max(1, rect.width), height: max(1, rect.height))
                        .clipShape(.rect(cornerRadius: radius, style: .continuous))
                        .position(x: rect.midX, y: rect.midY)
                        .opacity(imageOpacity)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: landing.serial) { _, _ in
                run(in: geo.frame(in: .global))
            }
        }
        .ignoresSafeArea()
        // Taps wait for the card to land.
        .allowsHitTesting(landing.snapshot != nil)
        .accessibilityHidden(true)
    }

    /// The hero card's frame, in this host's space. Main actor: the queue lives there.
    @MainActor
    private static func cardTarget(in container: CGRect) -> CGRect? {
        CelebrationQueue.shared.cardFrame.map {
            $0.offsetBy(dx: -container.minX, dy: -container.minY)
        }
    }

    private static func isOnScreen(_ r: CGRect?, height: CGFloat) -> Bool {
        r.map { $0.width > 0 && $0.minY >= 0 && $0.maxY <= height } ?? false
    }

    private func run(in container: CGRect) {
        guard landing.snapshot != nil else { return }
        let full = CGRect(origin: .zero, size: container.size)
        rect = full
        radius = 0
        imageOpacity = 1
        dim = 0.18
        let serial = landing.serial

        Task { @MainActor in
            // A beat for the cover to go and Home to lay out with the new card.
            try? await Task.sleep(for: .milliseconds(80))
            guard serial == landing.serial else { return }

            var target = Self.cardTarget(in: container)
            // Coming from another tab, Home may need one more layout pass before the card has a frame.
            if !Self.isOnScreen(target, height: full.height) {
                try? await Task.sleep(for: .milliseconds(120))
                guard serial == landing.serial else { return }
                target = Self.cardTarget(in: container)
            }
            let onScreen = Self.isOnScreen(target, height: full.height)

            if reduceMotion || !onScreen {
                withAnimation(.easeOut(duration: 0.3)) {
                    imageOpacity = 0
                    dim = 0
                }
                try? await Task.sleep(for: .milliseconds(320))
            } else if let target {
                withAnimation(Self.curve) {
                    rect = target
                    radius = 24
                    dim = 0
                }
                // The frame becomes the card: it fades over the second half of the fold.
                withAnimation(.easeOut(duration: 0.42).delay(Self.fold * 0.42)) {
                    imageOpacity = 0
                }
                try? await Task.sleep(for: .seconds(Self.fold))
                guard serial == landing.serial else { return }
                Haptics.tap()
            }
            guard serial == landing.serial else { return }
            landing.finish()
        }
    }
}
