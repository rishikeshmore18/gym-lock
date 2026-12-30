import AVFoundation
import Observation
import SwiftUI
import UIKit

/// The camera, for the message to the day they want to skip.
struct OBRecordPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var scenePhase

    @State private var take = OBRecordTake()
    @State private var hasArrived = false

    private static let lines = ["Why did you start?", "What does skipping cost you?", "What do you need to hear?"]

    var body: some View {
        ZStack {
            viewfinder
            shade
            if let problem = take.problem {
                trouble(problem)
            } else {
                TimelineView(.animation(paused: take.startedAt == nil)) { context in
                    controls(elapsed(at: context.date))
                }
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .foregroundStyle(.white)
        .opacity(hasArrived || layer.isStill ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: hasArrived)
        .animation(.easeOut(duration: 0.3), value: take.problem)
        .onAppear {
            hasArrived = true
            take.open(flow)
        }
        .onDisappear { take.leave() }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { take.leave() }
        }
        .onChange(of: flow.signal) { _, signal in
            guard !layer.isLeaving else { return }
            if signal?.kind == .recordAgain {
                take.again()
            } else if signal?.kind == .keepVideo {
                take.keep()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: take.comeBack()
            case .background: take.goAway()
            default: take.clip.pause()
            }
        }
    }

    private func elapsed(at date: Date) -> Double {
        if let start = take.startedAt { return min(OBRecordTake.longest, max(0, date.timeIntervalSince(start))) }
        return take.isReview || take.phase == .saving ? take.duration : 0
    }

    // MARK: Picture

    private var viewfinder: some View {
        ZStack {
            if let session = take.session {
                OBCameraView(session: session) { take.pictureChanged($0) }
                    .accessibilityHidden(true)
            }
            // A curtain, not a hidden camera: it lifts when a picture is there.
            LinearGradient(
                stops: [
                    Gradient.Stop(color: Color(obHex: 0x4A4A4E), location: 0),
                    Gradient.Stop(color: Color(obHex: 0x202022), location: 0.75),
                ],
                startPoint: UnitPoint(x: 0.4, y: 0),
                endPoint: UnitPoint(x: 0.6, y: 1)
            )
            .opacity(take.hasPicture ? 0 : 1)
            .animation(.easeOut(duration: 0.4), value: take.hasPicture)
            if take.isReview {
                OBClipView(player: take.clip.player)
                    .contentShape(.rect)
                    .onTapGesture { take.replay() }
                    .accessibilityElement()
                    .accessibilityLabel("Play your message")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { take.replay() }
                    .transition(.opacity)
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .clipped()
    }

    private var shade: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: .black.opacity(0.45), location: 0),
                Gradient.Stop(color: .black.opacity(0), location: 0.26),
                Gradient.Stop(color: .black.opacity(0), location: 0.6),
                Gradient.Stop(color: .black.opacity(0.6), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    /// Says what is wrong. The button below offers the way on.
    private func trouble(_ problem: OBRecordTake.Problem) -> some View {
        VStack(spacing: m.r(1.2)) {
            Text(problem.title)
                .font(.ob(m.r(2.4), 700))
                .tracking(-0.02 * m.r(2.4))
            Text(problem.detail)
                .font(.ob(m.r(1.6), 450))
                .opacity(0.72)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, m.r(4))
        .frame(width: m.column)
        .padding(.bottom, m.r(8))
        .accessibilityElement(children: .combine)
    }

    // MARK: Words and controls

    private func controls(_ seconds: Double) -> some View {
        ZStack {
            question(seconds)
            clockAndButton(seconds)
            hint(seconds)
        }
    }

    /// The questions move on at 10 and 20 seconds.
    private func question(_ seconds: Double) -> some View {
        let index = take.isReview ? 0 : min(Int(seconds / 10), Self.lines.count - 1)
        let text = take.isReview ? "This is the you who meant it." : Self.lines[index]
        let swap: AnyTransition = calm ? .opacity : .asymmetric(
            insertion: AnyTransition.offset(y: m.px(16)).combined(with: .opacity).animation(.ob(0.4, delay: 0.08)),
            removal: AnyTransition.offset(y: m.px(-16)).combined(with: .opacity).animation(.ob(0.3))
        )
        return ZStack(alignment: .top) {
            Color.clear
            OBHeadline(text, style: OBTextStyle(size: 2.9, tracking: -0.025, lineHeight: 1.12, alignment: .center), item: nil, color: .white)
                .fixedSize(horizontal: false, vertical: true)
                .id(text)
                .transition(swap)
        }
        .frame(height: m.r(8))
        .animation(.ob(0.4), value: text)
        .padding(.horizontal, m.r(2.6))
        .frame(width: m.column)
        .padding(.top, m.safeTop + m.r(8))
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    private func clockAndButton(_ seconds: Double) -> some View {
        let whole = Int(seconds)
        let clock = "0:\(whole < 10 ? "0" : "")\(whole)"
        return ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            Text(clock)
                .font(.ob(m.r(2.2), 600))
                .monospacedDigit()
                .padding(.bottom, take.isReview ? flow.footHeight + m.px(16) : m.safeBottom + m.r(16.4))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            recordButton(seconds, clock: clock)
                .padding(.bottom, m.safeBottom + m.r(6.4))
        }
    }

    private func recordButton(_ seconds: Double, clock: String) -> some View {
        let isRecording = take.startedAt != nil
        let canStop = isRecording && seconds >= OBRecordTake.shortest
        let isWaiting = !isRecording && !take.canRecord
        let progress = isRecording ? seconds / OBRecordTake.longest : 0
        let z: CGFloat = isRecording ? 1 : 0
        let width = m.r(0.5)
        return Button {
            guard !layer.isLeaving else { return }
            take.press()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: width)
                    .padding(m.r(0.3))
                // Where stopping starts to be possible.
                Capsule()
                    .fill(Color.white)
                    .frame(width: m.r(0.28), height: m.r(1.1))
                    .offset(y: -m.r(4.2))
                    .rotationEffect(.degrees(360 * OBRecordTake.shortest / OBRecordTake.longest))
                    .opacity(isRecording && !canStop ? 1 : 0)
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(m.r(0.3))
                    .opacity(progress > 0 ? 1 : 0)
                RoundedRectangle(cornerRadius: m.r(3.3 - z * 2.5), style: .circular)
                    .fill(OBTone.coral)
                    .frame(width: m.r(6.6 - z * 3.4), height: m.r(6.6 - z * 3.4))
                    .opacity(isRecording && !canStop ? 0.45 : 1)
                    .scaleEffect(canStop && !calm ? 1.08 : 1)
                    .animation(.ob(0.35, 0.7, calm: calm), value: canStop)
                    .animation(.ob(isRecording ? 0.35 : 0.3, calm: calm), value: isRecording)
            }
            .frame(width: m.r(9), height: m.r(9))
            .opacity(isWaiting ? 0.4 : 1)
            .animation(.easeOut(duration: 0.25), value: isWaiting)
            .contentShape(.circle)
        }
        .buttonStyle(OBPressStyle())
        .scaleEffect(take.isReview && !calm ? 0.6 : 1)
        .opacity(take.isReview ? 0 : 1)
        .animation(.ob(take.isReview ? 0.35 : 0.4, calm: calm), value: take.isReview)
        .allowsHitTesting(!take.isReview)
        .accessibilityHidden(take.isReview)
        .accessibilityLabel(isRecording ? "Stop recording" : "Record")
        .accessibilityValue(clock)
        .accessibilityHint(isRecording && !canStop ? "You can stop after 5 seconds" : "")
        .onChange(of: canStop) { _, can in
            if can { OBFeedback.select() }
        }
    }

    private func hint(_ seconds: Double) -> some View {
        let text: String = if take.startedAt != nil {
            if seconds < OBRecordTake.shortest {
                "You can stop after 5 seconds."
            } else {
                "Tap to stop."
            }
        } else if take.isSilent {
            "Microphone is off. This will have no sound."
        } else {
            "Only you can see this."
        }
        return Text(text)
            .font(.ob(m.r(1.4), 400))
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.25), value: text)
            .opacity(take.isReview ? 0 : 0.8)
            .animation(.ob(0.3), value: take.isReview)
            .scaleEffect(take.isTooEarly && !calm ? 1.06 : 1)
            .animation(.ob(0.25, 0.6), value: take.isTooEarly)
            .padding(.bottom, m.safeBottom + m.r(2.4))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
    }
}

// MARK: - One take

/// The camera and the clip that is not kept yet.
///
/// Nothing here waits for ever: opening, starting and saving each have a limit,
/// and past it the page says so and offers a way on.
@Observable
@MainActor
final class OBRecordTake {
    static let longest: Double = 30
    /// A message can be stopped from here on.
    static let shortest: Double = 5

    enum Phase: Equatable { case opening, ready, starting, recording, saving, review }

    enum Problem: Equatable {
        case denied, noCamera, noPicture, busy, failed

        var title: String {
            switch self {
            case .denied: "Camera is off."
            case .noCamera: "No camera here."
            case .noPicture: "No picture yet."
            case .busy: "The camera is busy."
            case .failed: "The camera did not open."
            }
        }

        var detail: String {
            switch self {
            case .denied: "Turn it on in Settings to leave yourself a message."
            case .noCamera: "This device has no camera to record with."
            case .noPicture: "The camera is on, but it sends no picture."
            case .busy: "Another app or a call is using it."
            case .failed: "Something stopped it. It often works the second time."
            }
        }
    }

    private(set) var phase: Phase = .opening
    private(set) var problem: Problem?
    private(set) var session: AVCaptureSession?
    private(set) var hasPicture = false
    private(set) var isSilent = false
    /// The camera's own start, not the tap.
    private(set) var startedAt: Date?
    private(set) var duration: Double = 0
    /// Pressed before a stop was possible: the hint answers.
    private(set) var isTooEarly = false
    let clip = OBClipPlayer()

    var isReview: Bool { phase == .review }
    var canRecord: Bool { phase == .ready && hasPicture }

    @ObservationIgnored private weak var flow: OBFlow?
    @ObservationIgnored private var camera: OBMessageCamera?
    @ObservationIgnored private var media: Day0Media?
    @ObservationIgnored private var isGone = false
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var hintTask: Task<Void, Never>?
    @ObservationIgnored private var awake: Bool?

    // MARK: Opening

    func open(_ flow: OBFlow) {
        guard self.flow == nil else { return }
        self.flow = flow
        openCamera()
    }

    private func openCamera() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return fail(.denied) }
        problem = nil
        phase = .opening
        flow?.recorder = .ready
        let camera = self.camera ?? OBMessageCamera(send: { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else {
                    if case let .ended(url?, _) = event { try? FileManager.default.removeItem(at: url) }
                    return
                }
                self.handle(event)
            }
        })
        self.camera = camera
        session = camera.session
        camera.start()
        allow(6) { $0.fail(.noPicture) }
    }

    /// A picture is really on the screen, or it is gone.
    func pictureChanged(_ new: Bool) {
        guard !isGone, new != hasPicture else { return }
        hasPicture = new
        guard new else { return }
        // It came late, after the page had given up on it.
        if problem == .noPicture || problem == .busy {
            problem = nil
            phase = .opening
            flow?.recorder = .ready
        }
        if phase == .opening { becomeReady() }
    }

    private func becomeReady() {
        limit?.cancel()
        phase = .ready
    }

    private func handle(_ event: OBMessageCamera.Event) {
        // What is left of a page that is gone is thrown away.
        guard !isGone else {
            if case let .ended(url?, _) = event { try? FileManager.default.removeItem(at: url) }
            return
        }
        switch event {
        case let .running(hasSound):
            isSilent = !hasSound
            if problem == .busy || problem == .failed {
                problem = nil
                flow?.recorder = .ready
                phase = .opening
                if !hasPicture { allow(6) { $0.fail(.noPicture) } }
            }
            if phase == .opening, hasPicture { becomeReady() }
        case .noCamera: fail(.noCamera)
        case .failed: if phase != .review { fail(.failed) }
        case .interrupted:
            // A recording that was cut off arrives by itself, as far as it got.
            if phase == .opening || phase == .ready { fail(.busy) }
        case .began: began()
        case let .ended(url, seconds): ended(url, seconds)
        }
    }

    private func fail(_ new: Problem) {
        limit?.cancel()
        settle()
        problem = new
        flow?.recorder = new == .denied ? .denied : .problem
        OBFeedback.boundary()
        UIAccessibility.post(notification: .announcement, argument: "\(new.title) \(new.detail)")
    }

    // MARK: Recording

    func press() {
        switch phase {
        case .ready where hasPicture: record()
        case .recording: stopIfLongEnough()
        default: OBFeedback.boundary()
        }
    }

    private func record() {
        guard let camera else { return }
        phase = .starting
        flow?.recorder = .recording
        OBFeedback.medium()
        camera.record(upTo: Self.longest)
        allow(3) { take in
            take.camera?.finish()
            take.settle()
            take.phase = .ready
            take.flow?.recorder = .ready
            take.flow?.show("The camera did not start. Try again.")
        }
    }

    private func began() {
        guard phase == .starting else {
            // Too late: the page had already given up on it.
            camera?.finish()
            return
        }
        phase = .recording
        startedAt = Date()
        awake = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        // iOS ends it at the longest length. This is only in case it does not.
        allow(Self.longest + 1.5) { $0.stop() }
    }

    private func stopIfLongEnough() {
        guard let startedAt else { return }
        guard Date().timeIntervalSince(startedAt) >= Self.shortest else {
            OBFeedback.boundary()
            isTooEarly = true
            hintTask?.cancel()
            hintTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                self?.isTooEarly = false
            }
            return
        }
        stop()
    }

    private func stop() {
        guard phase == .recording, let startedAt else { return }
        duration = min(Self.longest, Date().timeIntervalSince(startedAt))
        phase = .saving
        settle()
        OBFeedback.medium()
        camera?.finish()
        allow(5) { take in
            take.phase = .ready
            take.flow?.recorder = .ready
            take.flow?.show("That clip did not save. Try again.")
        }
    }

    private func settle() {
        startedAt = nil
        if let awake { UIApplication.shared.isIdleTimerDisabled = awake }
        awake = nil
    }

    private func ended(_ url: URL?, _ seconds: Double) {
        let wasExpected = phase == .starting || phase == .recording || phase == .saving
        limit?.cancel()
        settle()
        guard wasExpected else {
            if let url { try? FileManager.default.removeItem(at: url) }
            return
        }
        // A hair under five seconds was still a stop at five.
        guard let url, seconds >= Self.shortest - 0.6 else {
            if let url { try? FileManager.default.removeItem(at: url) }
            phase = .ready
            flow?.recorder = .ready
            flow?.show(url == nil ? "That clip did not record. Try again." : "That was too short. Try again.")
            return
        }
        guard let new = Self.store(url) else {
            phase = .ready
            flow?.recorder = .ready
            flow?.show("That clip did not save. Is your iPhone full?")
            return
        }
        media = new
        duration = min(Self.longest, seconds)
        hasPicture = false
        problem = nil
        phase = .review
        flow?.recorder = .review
        OBFeedback.success()
        // The camera lets go of the sound before the clip plays.
        camera?.stop { [weak self] in
            guard let self, isReview else { return }
            replay()
        }
    }

    // MARK: Afterwards

    func replay() {
        guard !isGone, let url = media?.fileURL else { return }
        clip.play(url)
    }

    func again() {
        clip.stop()
        discard()
        duration = 0
        hasPicture = false
        openCamera()
    }

    func keep() {
        guard let new = media, let flow else { return }
        let store = flow.system.store
        let old = store.profile.day0Media
        store.profile.day0Media = new
        if let old, old.kind == .video, old.fileName != new.fileName, let url = old.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        // Kept now, so leaving must not delete it.
        media = nil
        clip.stop()
        OBFeedback.success()
        flow.go(.stone)
    }

    /// The app went to the background: what was said is kept.
    func goAway() {
        clip.pause()
        if phase == .recording { stop() }
    }

    func comeBack() {
        guard !isGone, problem == .denied || problem == .busy else { return }
        openCamera()
    }

    func leave() {
        guard !isGone else { return }
        isGone = true
        limit?.cancel()
        hintTask?.cancel()
        settle()
        clip.stop()
        discard()
        camera?.stop()
    }

    private func discard() {
        if let url = media?.fileURL { try? FileManager.default.removeItem(at: url) }
        media = nil
    }

    /// Runs if nothing happens for this long.
    private func allow(_ seconds: Double, _ late: @escaping (OBRecordTake) -> Void) {
        limit?.cancel()
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !isGone else { return }
            late(self)
        }
    }

    /// Into the app's own folder, and out of the iCloud backup: "Stored only
    /// on this iPhone" has to be true.
    private static func store(_ url: URL) -> Day0Media? {
        let media = Day0Media(kind: .video, fileName: "day0-\(UUID().uuidString).mov", capturedAt: Date())
        guard var home = media.fileURL else { return nil }
        do {
            try FileManager.default.moveItem(at: url, to: home)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? home.setResourceValues(values)
            return media
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}
