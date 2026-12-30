import AVFoundation
import Combine
import Observation
import SwiftUI
import UIKit

/// The camera, for the 20-second message.
struct OBRecordPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var scenePhase

    @State private var take = OBRecordTake()
    @State private var line = 0
    @State private var hasArrived = false

    private static let lines = ["Why did you start?", "What does skipping cost you?", "What do you need to hear?"]

    var body: some View {
        ZStack {
            viewfinder
            shade
            problem
            if isUsable {
                question
                bottom
            }
        }
        .frame(width: m.size.width, height: m.size.height)
        .foregroundStyle(.white)
        .opacity(hasArrived || layer.isStill ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: hasArrived)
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
                line = 0
                take.again()
            } else if signal?.kind == .keepVideo {
                take.keep()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            take.clip.pause()
            if phase == .background { take.stop() }
        }
        // A call takes the camera away: what was said is kept.
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification).receive(on: RunLoop.main)) { _ in
            take.stop()
        }
        .task(id: take.startedAt) { await changeLines() }
    }

    private var isUsable: Bool {
        switch take.camera.availability {
        case .preparing, .ready: true
        default: take.media != nil
        }
    }

    private var isReview: Bool { take.media != nil }

    /// The questions move on at 7 and 14 seconds.
    private func changeLines() async {
        guard take.startedAt != nil else { return }
        line = 0
        for next in 1...2 {
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled, take.startedAt != nil else { return }
            line = next
        }
    }

    // MARK: Picture

    private var viewfinder: some View {
        ZStack {
            LinearGradient(
                stops: [
                    Gradient.Stop(color: Color(obHex: 0x4A4A4E), location: 0),
                    Gradient.Stop(color: Color(obHex: 0x202022), location: 0.75),
                ],
                startPoint: UnitPoint(x: 0.4, y: 0),
                endPoint: UnitPoint(x: 0.6, y: 1)
            )
            if take.camera.availability == .ready {
                CameraPreview(session: take.camera.session)
                    .accessibilityHidden(true)
            }
            if isReview {
                OBClipView(player: take.clip.player)
                    .contentShape(.rect)
                    .onTapGesture { take.replay() }
                    .accessibilityElement()
                    .accessibilityLabel("Play your message")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { take.replay() }
            }
        }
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

    /// No camera, or no permission: say so, and Back still works.
    @ViewBuilder
    private var problem: some View {
        if !isUsable {
            Text(problemText)
                .font(.ob(m.r(1.65), 500))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, m.r(4))
        }
    }

    private var problemText: String {
        switch take.camera.availability {
        case .permissionDenied: "Camera is off. You can add this later."
        case .noCameraFound: "This device has no camera. You can add this later."
        default: "The camera could not be opened. You can add this later."
        }
    }

    // MARK: Words

    private var shownLine: String {
        isReview ? "This is the you who meant it." : Self.lines[min(line, Self.lines.count - 1)]
    }

    private var question: some View {
        let text = shownLine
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

    // MARK: Controls

    private var bottom: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            TimelineView(.animation(paused: take.startedAt == nil)) { context in
                clockAndButton(elapsed(at: context.date))
            }
            Text("Only you can see this.")
                .font(.ob(m.r(1.4), 400))
                .opacity(isReview ? 0 : 0.8)
                .animation(.ob(0.3), value: isReview)
                .padding(.bottom, m.safeBottom + m.r(2.4))
                .allowsHitTesting(false)
        }
    }

    private func elapsed(at date: Date) -> Double {
        if let start = take.startedAt { return min(OBRecordTake.length, max(0, date.timeIntervalSince(start))) }
        return isReview ? take.duration : 0
    }

    private func clockAndButton(_ seconds: Double) -> some View {
        let whole = Int(seconds)
        let clock = "0:\(whole < 10 ? "0" : "")\(whole)"
        let resting = m.safeBottom + m.r(16.4)
        return ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            Text(clock)
                .font(.ob(m.r(2.2), 600))
                .monospacedDigit()
                .padding(.bottom, isReview ? flow.footHeight + m.px(16) : resting)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            recordButton(progress: take.startedAt == nil ? 0 : seconds / OBRecordTake.length, clock: clock)
                .padding(.bottom, m.safeBottom + m.r(6.4))
        }
    }

    private func recordButton(progress: Double, clock: String) -> some View {
        let isRecording = take.startedAt != nil
        let z: CGFloat = isRecording ? 1 : 0
        let side = m.r(9)
        let width = m.r(0.5)
        return Button {
            guard !layer.isLeaving else { return }
            take.press()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: width)
                    .padding(m.r(0.3))
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(m.r(0.3))
                    .opacity(progress > 0 ? 1 : 0)
                RoundedRectangle(cornerRadius: m.r(3.3 - z * 2.5), style: .circular)
                    .fill(OBTone.coral)
                    .frame(width: m.r(6.6 - z * 3.4), height: m.r(6.6 - z * 3.4))
                    .animation(.ob(isRecording ? 0.35 : 0.3, calm: calm), value: isRecording)
            }
            .frame(width: side, height: side)
            .contentShape(.circle)
        }
        .buttonStyle(OBPressStyle())
        .scaleEffect(isReview && !calm ? 0.6 : 1)
        .opacity(isReview ? 0 : 1)
        .animation(.ob(isReview ? 0.35 : 0.4, calm: calm), value: isReview)
        .allowsHitTesting(!isReview)
        .accessibilityHidden(isReview)
        .accessibilityLabel(isRecording ? "Stop recording" : "Record")
        .accessibilityValue(clock)
    }
}

// MARK: - One take

/// The camera and the clip that is not kept yet.
@Observable
@MainActor
private final class OBRecordTake {
    static let length: Double = 20
    private static let shortest: Double = 2

    private(set) var camera = Day0CameraModel()
    private(set) var startedAt: Date?
    /// Recorded, not yet kept.
    private(set) var media: Day0Media?
    private(set) var duration: Double = 0
    let clip = OBClipPlayer()

    @ObservationIgnored private weak var flow: OBFlow?
    @ObservationIgnored private var isGone = false
    /// Set when the finger stopped it, so the length is the one it saw.
    @ObservationIgnored private var stoppedAt: Date?
    @ObservationIgnored private var wasIdleTimerOff = false
    @ObservationIgnored private var playback: Task<Void, Never>?

    func open(_ flow: OBFlow) {
        guard self.flow == nil else { return }
        self.flow = flow
        startCamera()
    }

    private func startCamera() {
        camera.maximumDuration = Self.length
        camera.start(
            onCaptured: { [weak self] media in
                // Nobody is left to keep it.
                guard let self, !isGone else {
                    OBRecordTake.delete(media)
                    return
                }
                captured(media)
            },
            onFailure: { [weak self] _ in self?.failed() }
        )
    }

    func press() {
        if startedAt == nil { record() } else { stop() }
    }

    private func record() {
        guard media == nil, let flow else { return }
        camera.startRecording()
        guard camera.isRecording else { return }
        stoppedAt = nil
        startedAt = Date()
        flow.recorder = .recording
        wasIdleTimerOff = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func stop() {
        // A second tap tries again, in case the first came before the file opened.
        guard startedAt != nil else { return }
        stoppedAt = Date()
        camera.stopRecording()
    }

    /// The recording is over, however it ended. Returns its length.
    private func endRecording() -> Double {
        guard let start = startedAt else { return 0 }
        let seconds = min(Self.length, (stoppedAt ?? Date()).timeIntervalSince(start))
        startedAt = nil
        stoppedAt = nil
        UIApplication.shared.isIdleTimerDisabled = wasIdleTimerOff
        return seconds
    }

    private func captured(_ new: Day0Media) {
        let seconds = endRecording()
        guard seconds >= Self.shortest else {
            Self.delete(new)
            tooShort()
            return
        }
        duration = seconds
        media = new
        flow?.recorder = .review
        // The camera lets go of the sound before the clip plays.
        camera.stop()
        playback = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.replay()
        }
    }

    private func failed() {
        let wasShort = stoppedAt != nil
        let seconds = endRecording()
        flow?.recorder = .ready
        if wasShort, seconds < Self.shortest {
            tooShort()
        } else {
            flow?.show("That clip didn’t record. Try again.")
        }
    }

    private func tooShort() {
        flow?.recorder = .ready
        flow?.show("Hold on, that was too short.")
    }

    func replay() {
        guard !isGone, let url = media?.fileURL else { return }
        clip.play(url)
    }

    func again() {
        playback?.cancel()
        clip.stop()
        if let media { Self.delete(media) }
        media = nil
        duration = 0
        flow?.recorder = .ready
        camera = Day0CameraModel()
        startCamera()
    }

    func keep() {
        guard let new = media, let flow else { return }
        let store = flow.system.store
        let old = store.profile.day0Media
        store.profile.day0Media = new
        if let old, old.kind == .video, old.fileName != new.fileName { Self.delete(old) }
        // Kept now, so leaving must not delete it.
        media = nil
        playback?.cancel()
        clip.stop()
        OBFeedback.success()
        flow.go(.stone)
    }

    func leave() {
        guard !isGone else { return }
        isGone = true
        playback?.cancel()
        clip.stop()
        if startedAt != nil {
            camera.stopRecording()
            _ = endRecording()
        }
        if let media { Self.delete(media) }
        camera.stop()
    }

    private static func delete(_ media: Day0Media) {
        guard let url = media.fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
