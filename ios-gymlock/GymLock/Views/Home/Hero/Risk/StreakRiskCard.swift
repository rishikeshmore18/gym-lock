import SwiftUI

/// The hero card while the streak is at risk (FLOW, Flow 6; look approved by Rishi, 2026-12-26).
///
/// One number, one noun, one loss, and one of the two approved scenes (`RiskScene`, drawn at random)
/// in the chosen card style. It takes the hero
/// card's exact place and proportion; everything, type included, is sized from the card's width, so
/// every iPhone and iPad shows the same composition. The two ways out sit under it in
/// `StreakRiskActionRow`.
struct StreakRiskCard: View {
    let risk: StreakRiskBanner
    let style: HeroCardStyle
    let scene: RiskScene
    /// The display day "yyyy-MM-dd", for the once-a-day haptic.
    let dayKey: String
    /// Home is the visible tab and nothing covers it.
    let isVisible: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.heroMotionPaused) private var motionPaused

    @State private var clock = RiskClock()
    @State private var peak: RiskPeakLayers?
    @State private var tone: RiskToneLayers?
    @State private var horizon: RiskHorizonLayers?
    /// The art has loaded, or could not and the card runs without it.
    @State private var isReady = false
    @State private var onScreen = true
    @State private var mayBuzz = false
    @State private var quiet: Task<Void, Never>?

    private var isPaused: Bool { !isReady || !isVisible || !onScreen || motionPaused || scenePhase != .active }

    /// Plays again only on a new day, when more workouts are needed, or in the other style.
    private var buzzEntry: String { "\(dayKey)|risk-\(risk.needed)|\(style.rawValue)" }
    private var gateKey: String { "\(buzzEntry)|\(isPaused)|\(CelebrationQueue.shared.holdsHomeHaptics)" }

    var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / RiskMath.cardWidth
            let pixels = Self.pixelWidth(points: proxy.size.width, displayScale: displayScale)
            ZStack(alignment: .leading) {
                TimelineView(.animation(minimumInterval: HeroMotion.minimumInterval, paused: isPaused || reduceMotion)) { tl in
                    let T = reduceMotion ? nil : clock.advance(to: tl.date, running: !isPaused, buzz: mayBuzz, cues: cues)
                    Canvas { g, _ in
                        switch (style, scene) {
                        case (.ridge, .peak): RiskPeakArt.draw(g, k: k, T: T, layers: peak)
                        case (.ridge, .horizon): RiskHorizonArt.draw(g, k: k, T: T, week: week, layers: horizon)
                        case (.matrix, .peak): RiskToneArt.draw(g, k: k, T: T, layers: tone)
                        case (.matrix, .horizon): RiskGroundArt.draw(g, k: k, T: T, week: week)
                        }
                    }
                }
                words(k)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: ArtKey(pixels: pixels, week: week)) { await load(pixels) }
        }
        .background(style == .ridge ? MatrixLook.ridgeDark.card.color : MatrixLook.night.card.color)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.07), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 8)
        .onScrollVisibilityChange(threshold: 0.5) { onScreen = $0 }
        // Next time they come back it may be the other scene; changed here, where nobody sees it.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { RiskScenePicker.shared.draw() }
        }
        .onChange(of: gateKey, initial: true) { _, _ in openGateIfDue() }
        .onDisappear {
            quiet?.cancel()
            // The week is safe again (Home itself never leaves), so the paintings can go.
            Task {
                await RiskPeakCache.shared.clear()
                await RiskToneCache.shared.clear()
                await RiskHorizonCache.shared.clear()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(risk.notificationBody)
    }

    private var week: RiskWeek { RiskWeek(goal: risk.goal, needed: risk.needed, streakWeeks: risk.streakWeeks) }

    /// Repainted when the card's size or the week itself changes. Style and scene are the card's identity.
    private struct ArtKey: Hashable {
        var pixels: Int
        var week: RiskWeek
    }

    private var cues: [HapticCue] {
        switch (style, scene) {
        case (.ridge, .peak): RiskPeakArt.cues
        case (.ridge, .horizon): RiskHorizonArt.cues
        case (.matrix, .peak): RiskToneArt.cues
        case (.matrix, .horizon): RiskGroundArt.cues
        }
    }

    // MARK: Words

    /// Sizes are the prototype's points on a 357 pt card.
    private func words(_ k: CGFloat) -> some View {
        let u = k * 1000 / 357
        let design: Font.Design = style == .ridge ? .default : .rounded
        let paper = Color(red: 0.957, green: 0.957, blue: 0.949)
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(risk.needed)")
                .font(.system(size: 92 * u, weight: style == .ridge ? .black : .heavy, design: design))
                .tracking(-4.6 * u)
                .foregroundStyle(paper)
                // the line box is taller than the digit; without this the text would shrink to fit it
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 73.6 * u)
                .padding(.leading, -3 * u)
            Text(verbatim: risk.cardNoun)
                .font(.system(size: 23 * u, weight: style == .ridge ? .heavy : .bold, design: design))
                .tracking(-0.46 * u)
                .foregroundStyle(paper)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 23 * u)
                .padding(.top, 11 * u)
            (Text(verbatim: "or lose ").foregroundStyle(paper.opacity(0.66))
                + Text(verbatim: risk.cardLoss).fontWeight(.heavy).foregroundStyle(.white))
                .font(.system(size: 15 * u, weight: .medium, design: design))
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 18 * u)
                .padding(.top, 7 * u)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: 176 * u, alignment: .leading)
        .padding(.leading, 20 * u)
    }

    // MARK: Art

    private static func pixelWidth(points: CGFloat, displayScale: CGFloat) -> Int {
        Int(min(1500, max(1, points * displayScale)).rounded())
    }

    private func load(_ pixels: Int) async {
        guard pixels > 1 else { return }
        // Safe mode after a launch crash skips painted bitmaps, as the Ridge card does.
        if !CrashSentinel.heroSafeMode {
            switch (style, scene) {
            case (.ridge, .peak): peak = await RiskPeakCache.shared.layers(pixelWidth: pixels)
            case (.ridge, .horizon): horizon = await RiskHorizonCache.shared.layers(pixelWidth: pixels, week: week)
            case (.matrix, .peak): tone = await RiskToneCache.shared.layers(pixelWidth: pixels)
            case (.matrix, .horizon): break // all dots, nothing to paint ahead
            }
        }
        guard !Task.isCancelled else { return }
        isReady = true
    }

    // MARK: Haptics

    /// Opens once per entry, when the card can be seen, and restarts the scene so the taps land on
    /// their beats. The idle loop is always silent.
    private func openGateIfDue() {
        guard !isPaused, !CelebrationQueue.shared.holdsHomeHaptics else { return }
        let rotation = HeroRotationStore.shared
        guard !rotation.hapticsPlayed(buzzEntry) else { return }
        rotation.markHapticsPlayed(buzzEntry)
        clock.restart()
        if reduceMotion {
            HeroHapticPlayer.shared.play(.warning)
            return
        }
        mayBuzz = true
        quiet?.cancel()
        quiet = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            mayBuzz = false
        }
    }
}

/// The scene's own seconds. They only pass while the card can be seen, so the entrance never plays
/// behind the launch cover or another tab, and a pause never makes it jump.
@MainActor
private final class RiskClock {
    private var last: Date?
    private var seconds = 0.0
    private let haptics = HeroHapticScheduler()
    private var needsCues = true

    func restart() {
        last = nil
        seconds = 0
        needsCues = true
    }

    func advance(to date: Date, running: Bool, buzz: Bool, cues: [HapticCue]) -> Double {
        guard running else {
            last = nil
            return seconds
        }
        if let last { seconds += min(0.1, max(0, date.timeIntervalSince(last))) }
        last = date
        if needsCues {
            haptics.reset(cues: cues, at: seconds)
            needsCues = false
        }
        haptics.isActive = buzz
        haptics.tick(seconds)
        return seconds
    }
}

// MARK: - The two ways out

/// "reschedule for today" and "home workout", side by side under the card. One that can't be used is
/// left out and the other takes the whole row.
struct StreakRiskActionRow: View {
    let actions: StreakRiskActions
    let onReschedule: () -> Void
    let onHomeWorkout: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let label = actions.rescheduleLabel {
                Button {
                    Haptics.medium()
                    onReschedule()
                } label: {
                    line(label)
                        .foregroundStyle(.white)
                        .modifier(RiskActionShape(fill: Theme.ink, stroke: .clear))
                }
            }
            if actions.homeWorkoutsLeft > 0 {
                Button {
                    Haptics.tap()
                    onHomeWorkout()
                } label: {
                    VStack(spacing: 1) {
                        line("home workout")
                            .foregroundStyle(Theme.ink)
                        Text("\(actions.homeWorkoutsLeft) left this month")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    .modifier(RiskActionShape(fill: Theme.surface, stroke: Theme.border))
                }
                .accessibilityLabel("home workout, \(actions.homeWorkoutsLeft) left this month")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .buttonStyle(RiskActionPress())
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 14.5, weight: .semibold))
    }
}

private struct RiskActionShape: ViewModifier {
    let fill: Color
    let stroke: Color

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(fill, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 1)
            }
            .contentShape(.rect(cornerRadius: Theme.controlRadius))
    }
}

private struct RiskActionPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}
