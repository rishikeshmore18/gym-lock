//
//  HomeWorkoutPhotoView.swift
//  GymLock · the home workout photo step (host)
//
//  Apple Health had nothing after "finish", so a photo of the user, taken now, is the proof
//  (FLOW, Flow 4, Rishi 2026-12-06). The host owns the camera, the timing of the beats, the review,
//  the on-device person check, the 10-minute window and the sheets. The art and the message come
//  from one stage per card style: Ridge plays first light, Matrix plays swarm (UI-RULES §14 item 9).
//
//      art (camera warms underneath) -> message 4.5 s (a tap skips) -> opening -> live camera
//      shutter -> review (Retake / Use Photo) -> "looking for you" -> counted. -> Home + done flow
//
//  Coming back later than the intro (the app was left, or relaunched) goes straight to the camera.
//
//  Approved prototype: docs/prototypes/home-workout-photo-step.html
//

import SwiftUI
import UIKit

struct HomeWorkoutPhotoView: View {
    let session: GymSession
    /// The workout counted: the morning lands on Home, where the done flow plays.
    let onCounted: () -> Void
    /// "don't count it", or "ok" after the 10 minutes ran out.
    let onUncounted: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(GymSessionCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HeroCardStyle.storageKey) private var cardStyleRaw = HeroCardStyle.default.rawValue

    @State private var camera = ProgressPhotoCameraModel()
    @State private var facts: HomeWorkoutFacts?
    /// The style is read once, so a change in Preferences can't swap the art mid-step.
    @State private var style: HeroCardStyle?
    @State private var appearedAt = Date()
    /// True when the step was opened after its intro would already be over.
    @State private var skipsIntro = false
    @State private var messageSkippedAt: Date?
    @State private var phase: Phase = .camera
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var isConfirmingDecline = false
    @State private var countedBeatStarted = false
    @State private var tookOverHapticPlayed = false
    /// When the shutter was pressed: the photo's time for the 10-minute rule.
    @State private var capturedAt: Date?

    private enum Phase: Equatable {
        case camera
        case review(Data, UIImage)
        case checking(Data, UIImage)
        case counted(UIImage?)
    }

    private var isCounted: Bool { session.state == .homeWorkoutVerified }

    /// When the 10-minute photo window closes.
    private var deadline: Date {
        (session.homeWorkoutFinishedAt ?? session.photoStepStartedAt ?? appearedAt)
            .addingTimeInterval(HomeWorkoutRules.photoWindow)
    }

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let full = CGSize(
                width: geo.size.width + insets.leading + insets.trailing,
                height: geo.size.height + insets.top + insets.bottom
            )
            TimelineView(.animation) { tl in
                let clock = makeClock(at: tl.date, size: full, insets: insets)
                let remaining = deadline.timeIntervalSince(tl.date)
                content(clock: clock, remaining: remaining, size: full, insets: insets)
                    .onChange(of: clock.beat) { _, beat in
                        if beat == .opening, !tookOverHapticPlayed {
                            tookOverHapticPlayed = true
                            Haptics.tap()
                        }
                    }
                    .onChange(of: remaining <= 0) { _, expired in
                        if expired, !isCounted { camera.stop() }
                    }
            }
            .ignoresSafeArea()
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .onAppear(perform: prepare)
        .onDisappear {
            toastTask?.cancel()
            camera.stop()
        }
        .task(id: isCounted) {
            // Health can land while the camera is up: same short beat, then Home.
            guard isCounted else { return }
            await playCountedBeat(image: nil)
        }
        .confirmationDialog(PhotoStepCopy.declineTitle, isPresented: $isConfirmingDecline, titleVisibility: .visible) {
            Button(PhotoStepCopy.decline, role: .destructive) {
                camera.stop()
                onUncounted()
            }
            Button(PhotoStepCopy.keepGoing, role: .cancel) {}
        } message: {
            Text(PhotoStepCopy.declineMessage)
        }
        .blocksHeroHaptics("homeWorkoutPhoto")
    }

    // MARK: - Layers

    @ViewBuilder
    private func content(clock: PhotoStepClock, remaining: TimeInterval, size: CGSize, insets: EdgeInsets) -> some View {
        let expired = remaining <= 0 && !isCounted && !isBusyWithPhoto
        ZStack {
            Color.black

            // The camera warms from the first frame, so it is ready when the art hands over.
            feed(clock: clock)

            if let facts, let style, !expired, case .camera = phase {
                stage(style: style, clock: clock, facts: facts, size: size, insets: insets)
                    .allowsHitTesting(false)
            }

            switch phase {
            case .camera:
                if !expired {
                    cameraChrome(clock: clock, remaining: remaining, size: size, insets: insets)
                }
            case let .review(_, image):
                photoLayer(image)
                reviewChrome(insets: insets)
            case let .checking(_, image):
                photoLayer(image)
                statusOverlay(text: PhotoStepCopy.looking, symbol: nil)
            case let .counted(image):
                if let image { photoLayer(image) }
                statusOverlay(text: PhotoStepCopy.counted, symbol: "checkmark")
            }

            if expired {
                expiredScreen(insets: insets)
                    .transition(.opacity)
            }

            if let toast {
                Text(toast)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .viewfinderGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 24)
                    .position(x: size.width / 2, y: shutterCenter(size: size, insets: insets).y - 96)
                    .transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture {
            // A tap anywhere moves the message on.
            if clock.beat == .message, messageSkippedAt == nil { messageSkippedAt = Date() }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.settle, value: phase)
        .animation(.easeInOut(duration: 0.25), value: toast)
        .animation(.easeInOut(duration: 0.3), value: expired)
    }

    private var isBusyWithPhoto: Bool {
        switch phase {
        case .checking, .counted: true
        default: false
        }
    }

    /// The live feed: blurred and dim behind the art and the message, in focus from the opening.
    @ViewBuilder
    private func feed(clock: PhotoStepClock) -> some View {
        let warm: Double = {
            switch clock.beat {
            case .art, .message: return 1
            case .opening: return 1 - clock.progress(PhotoStepTiming.openingDuration(reduceMotion: reduceMotion))
            case .live: return 0
            }
        }()
        if camera.availability == .ready {
            CameraPreview(session: camera.session)
                .blur(radius: 18 * warm)
                .overlay(Color.black.opacity(0.45 * warm))
                .clipped()
        }
    }

    @ViewBuilder
    private func stage(style: HeroCardStyle, clock: PhotoStepClock, facts: HomeWorkoutFacts, size: CGSize, insets: EdgeInsets) -> some View {
        let message = PhotoStepCopy.message(streakWeeks: facts.streakWeeks)
        let workout = workoutFrame(facts: facts, size: size, insets: insets, now: clock.now)
        switch style {
        case .ridge: RidgeFirstLightPhotoStage(clock: clock, message: message, workout: workout)
        case .matrix: MatrixSwarmPhotoStage(clock: clock, message: message, workout: workout)
        }
    }

    private func photoLayer(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .clipped()
            .accessibilityHidden(true)
    }

    // MARK: - Camera chrome

    @ViewBuilder
    private func cameraChrome(clock: PhotoStepClock, remaining: TimeInterval, size: CGSize, insets: EdgeInsets) -> some View {
        let shown: Double = {
            switch clock.beat {
            case .art, .message: return 0
            case .opening: return clock.progress(PhotoStepTiming.openingDuration(reduceMotion: reduceMotion))
            case .live: return 1
            }
        }()
        let center = shutterCenter(size: size, insets: insets)
        let isLive = clock.beat == .live
        // Ridge's stage draws the shutter itself (the sun lands as it) until the camera is live.
        let showsShutter = isLive || style == .matrix

        ZStack {
            // Top: close and the time left.
            HStack(alignment: .center) {
                ViewfinderCloseButton { isConfirmingDecline = true }
                    .frame(width: 44, height: 44)
                Spacer()
                timeChip(remaining: remaining)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 20)
            .frame(width: size.width)
            .position(x: size.width / 2, y: insets.top + 8 + 22)

            if camera.availability == .ready {
                Text(PhotoStepCopy.frameHint)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .position(x: size.width / 2, y: center.y - PhotoShutterMetrics.diameter / 2 - 26)

                if showsShutter {
                    Button {
                        camera.capture()
                    } label: {
                        PhotoShutterGlyph()
                            .opacity(camera.isCapturing ? 0.6 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isLive || camera.isCapturing)
                    .accessibilityLabel("take photo")
                    .position(center)
                }

                if camera.canFlip {
                    Button {
                        Haptics.tap()
                        camera.flip()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .viewfinderGlass(in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isLive)
                    .accessibilityLabel("flip camera")
                    .position(x: center.x + 110, y: center.y)
                }
            } else if isLive {
                cameraUnavailable(size: size)
            }
        }
        .opacity(shown)
        .allowsHitTesting(isLive)
    }

    private func timeChip(remaining: TimeInterval) -> some View {
        let seconds = max(0, Int(remaining.rounded(.up)))
        let text = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        // The one coral element, only in the last minute.
        let late = seconds < 60
        return HStack(spacing: 7) {
            Circle()
                .fill(late ? Theme.accent : Color.white.opacity(0.6))
                .frame(width: 7, height: 7)
            Text(PhotoStepCopy.timeLeft(text))
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .viewfinderGlass(in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(seconds / 60) minutes \(seconds % 60) seconds left to take the photo")
    }

    @ViewBuilder
    private func cameraUnavailable(size: CGSize) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(PhotoStepCopy.cameraOffTitle)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
            Text(PhotoStepCopy.cameraOffBody)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            if camera.availability == .permissionDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    Text(PhotoStepCopy.openSettings)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 24)
                        .frame(height: 52)
                        .background(Color.white, in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, Theme.pageMargin)
        .frame(width: size.width)
        .position(x: size.width / 2, y: size.height / 2)
    }

    // MARK: - Review and result

    private func reviewChrome(insets: EdgeInsets) -> some View {
        VStack {
            Spacer()
            HStack {
                Button {
                    Haptics.tap()
                    phase = .camera
                } label: {
                    Text(PhotoStepCopy.retake)
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 48)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    Haptics.tap()
                    if case let .review(data, image) = phase { usePhoto(data, image) }
                } label: {
                    Text(PhotoStepCopy.usePhoto)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22)
                        .frame(height: 48)
                        .background(.white, in: .capsule)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, insets.bottom + 24)
        }
    }

    private func statusOverlay(text: String, symbol: String?) -> some View {
        ZStack {
            Color.black.opacity(0.45)
            VStack(spacing: 12) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    ProgressView().tint(.white)
                }
                Text(text)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func expiredScreen(insets: EdgeInsets) -> some View {
        ZStack {
            Color.black
            VStack(spacing: 12) {
                Spacer()
                Text(PhotoStepCopy.expiredTitle)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(PhotoStepCopy.expiredBody)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                Spacer()
                Button {
                    Haptics.tap()
                    onUncounted()
                } label: {
                    Text(PhotoStepCopy.ok)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: HomeWorkoutLayout.buttonHeight)
                        .background(Color.white, in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.bottom, insets.bottom + HomeWorkoutLayout.buttonBottomInset)
            }
            .padding(.horizontal, Theme.pageMargin)
        }
    }

    // MARK: - Actions

    private func usePhoto(_ data: Data, _ image: UIImage) {
        phase = .checking(data, image)
        Task { @MainActor in
            guard await PersonInPhotoCheck.containsPerson(data) else {
                phase = .camera
                showToast(PhotoStepCopy.noPerson)
                return
            }
            // Already counted (Health landed meanwhile): the beat is running, nothing to save.
            guard !isCounted else { return }
            let counted = await coordinator.submitHomeWorkoutPhoto(data, takenAt: capturedAt ?? Date())
            if counted {
                await playCountedBeat(image: image)
            } else if case .checking = phase {
                phase = .camera
                showToast(PhotoStepCopy.notSaved)
            }
        }
    }

    /// "counted." for a moment, then Home, where the done flow plays.
    private func playCountedBeat(image: UIImage?) async {
        guard !countedBeatStarted else { return }
        countedBeatStarted = true
        camera.stop()
        if case let .checking(_, shot) = phase {
            phase = .counted(image ?? shot)
        } else {
            phase = .counted(image)
        }
        Haptics.commit()
        try? await Task.sleep(for: .seconds(1.1))
        onCounted()
    }

    private func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    // MARK: - Timing and data

    private func prepare() {
        guard facts == nil else { return }
        let pause = PauseFactsProvider.facts(store: store, coordinator: coordinator, session: session, context: .windowOpen)
        facts = HomeWorkoutFacts(
            streakWeeks: pause.streakWeeks,
            weekDone: pause.weekDone,
            weekGoal: pause.weekGoal,
            week: pause.week,
            homeLeft: pause.homeLeft,
            healthUsable: coordinator.health.isUsable
        )
        let resolved = HeroCardStyle(rawValue: cardStyleRaw) ?? .default
        style = resolved
        appearedAt = Date()
        // Opened after the intro would have ended (left the app, relaunched): straight to the camera.
        let start = session.photoStepStartedAt ?? appearedAt
        skipsIntro = appearedAt.timeIntervalSince(start) > PhotoStepTiming.introDuration(resolved, reduceMotion: reduceMotion)
        if skipsIntro { tookOverHapticPlayed = true }

        camera.start(
            onCaptured: { data in
                guard case .camera = phase, let image = UIImage(data: data) else { return }
                capturedAt = Date()
                phase = .review(data, image)
            },
            onFailure: { message in showToast(message.lowercased()) }
        )
    }

    private func makeClock(at date: Date, size: CGSize, insets: EdgeInsets) -> PhotoStepClock {
        let resolved = style ?? .default
        let art = PhotoStepTiming.artDuration(resolved, reduceMotion: reduceMotion)
        let opening = PhotoStepTiming.openingDuration(reduceMotion: reduceMotion)
        let start = session.photoStepStartedAt ?? appearedAt
        let t = max(0, date.timeIntervalSince(start))
        let messageEnd = min(art + PhotoStepTiming.message, messageSkippedAt.map { max(art, $0.timeIntervalSince(start)) } ?? .infinity)

        let beat: PhotoStepBeat
        let age: Double
        if skipsIntro || t >= messageEnd + opening {
            beat = .live
            age = skipsIntro ? t : t - messageEnd - opening
        } else if t < art {
            beat = .art
            age = t
        } else if t < messageEnd {
            beat = .message
            age = t - art
        } else {
            beat = .opening
            age = t - messageEnd
        }
        let progress = beat == .message ? min(1, max(0, (t - art) / PhotoStepTiming.message)) : (beat == .art ? 0 : 1)
        return PhotoStepClock(
            beat: beat,
            age: age,
            messageProgress: progress,
            size: size,
            safeTop: insets.top,
            safeBottom: insets.bottom,
            shutterCenter: shutterCenter(size: size, insets: insets),
            reduceMotion: reduceMotion,
            now: date.timeIntervalSinceReferenceDate
        )
    }

    private func shutterCenter(size: CGSize, insets: EdgeInsets) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height - insets.bottom - PhotoShutterMetrics.bottomInset)
    }

    /// The workout as it stood at "finish", for the stage's first frame.
    private func workoutFrame(facts: HomeWorkoutFacts, size: CGSize, insets: EdgeInsets, now: Double) -> HomeWorkoutFrame {
        let started = session.quickWorkoutStartedAt ?? session.homeWorkoutFinishedAt ?? appearedAt
        let finished = session.homeWorkoutFinishedAt ?? appearedAt
        let elapsed = max(HomeWorkoutClock.minimum, finished.timeIntervalSince(started))
        return HomeWorkoutFrame(
            facts: facts,
            phase: .running,
            setupAge: 3600,
            runAge: elapsed,
            elapsed: elapsed,
            size: size,
            safeTop: insets.top,
            safeBottom: insets.bottom,
            reduceMotion: reduceMotion,
            now: now
        )
    }
}
