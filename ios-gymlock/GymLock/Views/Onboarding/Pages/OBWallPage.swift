import AVFoundation
import CoreMedia
import Observation
import SwiftUI
import UIKit

/// The first page: the app's own chains, broken by five taps. Exactly the
/// animation that was already in the app.
struct OBChainsPage: View {
    @Environment(OBFlow.self) private var flow
    @State private var isGoing = false
    @State private var isRevealed = false

    var body: some View {
        ZStack {
            GymLockIntroView.darkBackground
            // Its clock must not run behind the launch logo.
            if !LaunchCover.shared.isHoldingApp || isRevealed {
                GymLockIntroView(variant: .classic, onFinished: finish, onContinue: leave)
                    .environment(\.colorScheme, .dark)
                    .onAppear { isRevealed = true }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The GymLock logo in chains")
        .accessibilityHint("Double tap to break free")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, leave)
        .task { OBWallFilm.shared.prepare() }
    }

    private func finish() {
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            leave()
        }
    }

    private func leave() {
        guard !isGoing, flow.page == .chains else { return }
        isGoing = true
        flow.go(.wall)
    }
}

/// The wall of reasons. A film that waits for a tap four times, then falls.
///
/// While it waits, a full-size still lies on the paused film, so the words on
/// the wall are sharp. At the end the camera goes through the keyhole into the
/// first page.
struct OBWallPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var wall = OBWallModel()

    var body: some View {
        ZStack {
            Color.black
                .mask { OBKeyholeHole(progress: wall.exit).fill(style: FillStyle(eoFill: true)) }
            film
                .mask { OBKeyholeHole(progress: wall.exit).fill(style: FillStyle(eoFill: true)) }
            shade
            words
            tapHint
        }
        .frame(width: m.size.width, height: m.size.height)
        .contentShape(.rect)
        .onTapGesture { wall.tap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A wall with everything that got in the way")
        .accessibilityHint("Double tap four times to break it")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { wall.tap() }
        .onAppear {
            wall.onLeave = { flow.passWall() }
            wall.start(calm: calm)
        }
        .onDisappear { wall.stop() }
        .task {
            // The hint pulses twice when the wall first waits.
            while !wall.isWaiting {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            await flow.coach("wall", after: 0.9, every: 0.9, isWanted: { wall.hits == 0 && flow.page == .wall }) { _ in
                wall.pulse += 1
            }
        }
    }

    /// The film fills the screen like a photo would, and zooms at the end.
    private var film: some View {
        ZStack {
            OBFilmLayer(player: OBWallFilm.shared.player)
            ForEach(0..<4, id: \.self) { index in
                if let still = OBWallFilm.shared.stills[index] {
                    Image(uiImage: still)
                        .resizable()
                        .scaledToFill()
                        .frame(width: m.size.width, height: m.size.height)
                        .clipped()
                        .opacity(wall.still == index ? 1 : 0)
                        .animation(.linear(duration: wall.still == index ? 0.18 : 0.07), value: wall.still)
                }
            }
        }
        .modifier(OBShake(amount: wall.shake, trigger: wall.shakeCount))
        .modifier(OBKeyholeZoom(progress: wall.exit))
    }

    /// Darkens the lower part, so white words stay readable on the stone.
    private var shade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0), location: 0),
                .init(color: .black.opacity(0.955), location: 0.56),
                .init(color: .black.opacity(0.955), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: m.size.height * 0.36)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .opacity(wall.isShaded ? 1 : 0)
        .animation(.ob(0.8), value: wall.isShaded)
    }

    private var words: some View {
        ZStack {
            if let line = wall.line {
                VStack(spacing: 0) {
                    ForEach(Array(line.enumerated()), id: \.offset) { index, text in
                        OBWallLine(text: text, delay: Double(index) * 0.55, size: line.count > 1 ? 3.45 : 3.75)
                    }
                }
                .id(line)
                .transition(.offset(y: m.px(-10)).combined(with: .opacity).animation(.ob(0.25)))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, m.safeBottom + m.r(11.4))
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(.ob(0.3), value: wall.line)
            }

    private var tapHint: some View {
        VStack(spacing: m.r(1.3)) {
            Text("Tap to break the wall")
                .font(.ob(m.r(1.65), 600))
                .foregroundStyle(.white)
                .keyframeAnimator(initialValue: CGFloat(1), trigger: wall.pulse) { [calm] content, scale in
                    content.scaleEffect(calm ? 1 : scale)
                } keyframes: { _ in
                    SpringKeyframe(1.12, duration: 0.18)
                    SpringKeyframe(1, duration: 0.5, spring: Spring(response: 0.42, dampingRatio: 0.4))
                }
            HStack(spacing: m.r(0.8)) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index < wall.hits ? 1 : 0.28))
                        .frame(width: m.r(2.8), height: m.r(0.3))
                        .animation(.ob(0.3), value: wall.hits)
                }
            }
        }
        .padding(.bottom, m.safeBottom + m.r(4.6))
        .frame(maxHeight: .infinity, alignment: .bottom)
        .opacity(wall.isHintShown ? 1 : 0)
        .animation(.ob(0.5), value: wall.isHintShown)
    }
}

private struct OBWallLine: View {
    let text: String
    let delay: Double
    let size: CGFloat

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isUp = false

    var body: some View {
        Text(text)
            .font(.ob(m.r(size), 700))
            .tracking(-0.034 * m.r(size))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .opacity(isUp ? 1 : 0)
            .offset(y: isUp || calm ? 0 : m.px(18))
            .animation(.ob(0.6, delay: delay), value: isUp)
            .onAppear { isUp = true }
    }
}

/// The hit runs through the whole picture and dies down in a third of a second.
private struct OBShake: ViewModifier {
    let amount: CGFloat
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, progress in
            let force = amount * (progress == 0 ? 0 : 1 - progress)
            view
                .scaleEffect(1 + 0.022 * force)
                .offset(x: sin(progress * 34) * 5 * force * force, y: cos(progress * 40) * 7 * force * force)
        } keyframes: { _ in
            LinearKeyframe(0.001, duration: 0.001)
            LinearKeyframe(1, duration: 0.42)
        }
    }
}

// MARK: - Through the keyhole

/// The keyhole on the last picture of the film, and the way into it.
nonisolated private enum OBKeyhole {
    /// Its outline, as shares of the film's picture.
    static let outline: [(CGFloat, CGFloat)] = [
        (0.49223, 0.50114), (0.50518, 0.50084), (0.51360, 0.50234), (0.52202, 0.50562), (0.52785, 0.51070),
        (0.52849, 0.51579), (0.52331, 0.52176), (0.51360, 0.52565), (0.52202, 0.54597), (0.52072, 0.54837),
        (0.47733, 0.54777), (0.48575, 0.52565), (0.47345, 0.51967), (0.47086, 0.51459), (0.47151, 0.51100),
        (0.47733, 0.50562), (0.48381, 0.50293),
    ]

    static func points(in size: CGSize) -> [CGPoint] {
        // The film fills the screen, so a part of it is cut off.
        let scale = max(size.width / 540, size.height / 1170)
        let x0 = (size.width - 540 * scale) / 2, y0 = (size.height - 1170 * scale) / 2
        return outline.map { CGPoint(x: x0 + $0.0 * 540 * scale, y: y0 + $0.1 * 1170 * scale) }
    }

    static func center(in size: CGSize) -> CGPoint {
        let all = points(in: size)
        let xs = all.map(\.x), ys = all.map(\.y)
        let (x0, x1) = (xs.min() ?? 0, xs.max() ?? 0), (y0, y1) = (ys.min() ?? 0, ys.max() ?? 0)
        return CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2 - (y1 - y0) * 0.1)
    }

    static func zoom(_ progress: CGFloat, in size: CGSize) -> (scale: CGFloat, shift: CGFloat) {
        let eased = progress * progress * (1.7 - 0.7 * progress)
        return (
            exp(log(max(2, size.width / 4)) * eased),
            (size.height * 0.45 - center(in: size).y) * min(1, eased * 1.3)
        )
    }
}

/// The wall with a keyhole cut out of it, growing.
nonisolated private struct OBKeyholeHole: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        guard progress > 0 else { return path }
        let center = OBKeyhole.center(in: rect.size)
        let zoom = OBKeyhole.zoom(progress, in: rect.size)
        path.addLines(OBKeyhole.points(in: rect.size).map {
            CGPoint(x: center.x + ($0.x - center.x) * zoom.scale, y: center.y + zoom.shift + ($0.y - center.y) * zoom.scale)
        })
        path.closeSubpath()
        return path
    }
}

/// The film grows with its keyhole.
nonisolated private struct OBKeyholeZoom: GeometryEffect {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard progress > 0 else { return ProjectionTransform(.identity) }
        let center = OBKeyhole.center(in: size)
        let zoom = OBKeyhole.zoom(progress, in: size)
        return ProjectionTransform(
            CGAffineTransform(translationX: center.x, y: center.y + zoom.shift)
                .scaledBy(x: zoom.scale, y: zoom.scale)
                .translatedBy(x: -center.x, y: -center.y)
        )
    }
}

// MARK: - The film

/// The film and its stills, loaded while the chains are still up.
@MainActor
final class OBWallFilm {
    static let shared = OBWallFilm()

    let player: AVPlayer = {
        let player = AVPlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.automaticallyWaitsToMinimizeStalling = false
        return player
    }()
    private(set) var stills: [Int: UIImage] = [:]

    func prepare() {
        guard player.currentItem == nil, let url = Bundle.main.url(forResource: "ob_wall", withExtension: "mp4") else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        Task {
            for index in 0..<4 {
                let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let url = Bundle.main.url(forResource: "ob_hold\(index)", withExtension: "webp"),
                          let data = try? Data(contentsOf: url)
                    else { return nil }
                    return UIImage(data: data)?.preparingForDisplay()
                }.value
                stills[index] = image
            }
        }
    }

    func release() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        stills = [:]
    }
}

/// Where the film stands, what is written on it, and what a tap does.
@Observable
@MainActor
private final class OBWallModel {
    /// Seconds in the film: the four waits, the fall, the logo's landing.
    private static let marks: [Double] = [7.9583, 9.1458, 10.3333, 11.5208]
    private static let pullBack = 6.25
    private static let ignition = 13.0
    private static let length = 15.1875

    private(set) var hits = 0
    private(set) var isWaiting = false
    private(set) var still: Int?
    private(set) var line: [String]?
    private(set) var isShaded = false
    private(set) var isHintShown = false
    private(set) var shake: CGFloat = 0
    private(set) var shakeCount = 0
    /// 0 to 1, the way through the keyhole.
    private(set) var exit: CGFloat = 0
    var pulse = 0

    @ObservationIgnored var onLeave: () -> Void = {}
    @ObservationIgnored private var wanted = 0
    @ObservationIgnored private var cues: [Cue] = []
    @ObservationIgnored private var hasSpoken = false
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored private var isLeaving = false
    @ObservationIgnored private var isCalm = false
    @ObservationIgnored private var tokens: [any NSObjectProtocol] = []

    /// Something that happens at a moment of the film.
    private struct Cue {
        var at: Double
        var run: () -> Void
    }

    private var player: AVPlayer { OBWallFilm.shared.player }
    private var time: Double { player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0 }

    func start(calm: Bool) {
        isCalm = calm
        OBWallFilm.shared.prepare()
        IntroHaptics.shared.prepare()
        cues = [0.33, 2.1, 3.4, 4.9].map { Cue(at: $0) { OBFeedback.soft() } }
        cues.append(Cue(at: Self.pullBack) { [weak self] in
            self?.hit(0.35)
            IntroHaptics.shared.land()
        })
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.playImmediately(atRate: 1)
        OBTicker.shared.run(self) { [weak self] _ in self?.frame() ?? false }

        // A call or the Home Screen pauses the film. Coming back it goes on,
        // unless it was waiting for a tap.
        let token = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isWaiting, !self.hasEnded else { return }
                self.player.play()
            }
        }
        tokens.append(token)

        // Without the film there is nothing to break: go straight on.
        if player.currentItem == nil { leave() }
    }

    func stop() {
        OBTicker.shared.stop(self)
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        IntroHaptics.shared.shutdown()
        OBWallFilm.shared.release()
    }

    func tap() {
        if hasEnded {
            leave()
            return
        }
        guard hits < 4 else { return }
        // Before the wall is there, a tap only hurries the walk up to it.
        if hits == 0, time < Self.marks[0] - 0.05 {
            player.rate = 2.6
            return
        }
        wanted = min(4, max(wanted, hits) + 1)
        if isWaiting { next() } else { player.rate = 1.7 }
    }

    private func next() {
        isWaiting = false
        still = nil
        hits += 1
        if hits == 1 { line = nil }
        hit(hits < 4 ? 0.55 + CGFloat(hits) * 0.08 : 1)
        if hits < 4 {
            IntroHaptics.shared.tap(level: hits)
            [OBSound.hit1, .hit2, .hit3][hits - 1].play()
        } else {
            IntroHaptics.shared.chainBreak()
            OBSound.hit4.play()
            OBSound.collapse.play()
            isHintShown = false
            isShaded = false
            cues = [
                Cue(at: Self.ignition) { IntroHaptics.shared.slam() },
                Cue(at: Self.ignition + 0.55) { [weak self] in self?.line = ["That was step one.", "Now build the habit."] },
                Cue(at: Self.length - 0.1) { [weak self] in self?.end() },
            ]
        }
        player.playImmediately(atRate: wanted > hits ? 1.7 : 1)
    }

    private func end() {
        hasEnded = true
        player.pause()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            self?.leave()
        }
    }

    /// Through the keyhole, into the first page.
    private func leave() {
        guard !isLeaving else { return }
        isLeaving = true
        hasEnded = true
        OBFeedback.soft()
        OBSound.open.play()
        line = nil
        // The first page is already behind the wall; the hole shows it.
        onLeave()
        if !isCalm { withAnimation(.linear(duration: 1.25)) { exit = 1 } }
    }

    private func hit(_ force: CGFloat) {
        guard !isCalm else { return }
        shake = force
        shakeCount += 1
    }

    /// Reads the film's own clock, so words, haptics and pictures agree even
    /// when a frame is late.
    private func frame() -> Bool {
        let now = time
        while let cue = cues.first, now >= cue.at {
            cues.removeFirst()
            cue.run()
        }
        guard hits < 4, !isWaiting, !hasEnded else { return !isLeaving }
        if hits == 0, !hasSpoken, now > Self.marks[0] - 0.55 {
            hasSpoken = true
            isShaded = true
            line = ["Take the first step."]
            player.rate = 1
        }
        if now >= Self.marks[hits] {
            if wanted > hits {
                next()
            } else {
                player.pause()
                isWaiting = true
                still = hits
                if hits == 0 { isHintShown = true }
            }
        }
        return true
    }
}

private struct OBFilmLayer: UIViewRepresentable {
    let player: AVPlayer

    final class Host: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.backgroundColor = .black
        view.playerLayer?.player = player
        view.playerLayer?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: Host, context: Context) {}
}
