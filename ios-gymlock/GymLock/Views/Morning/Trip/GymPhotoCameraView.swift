import SwiftUI

/// The gym photo camera on the trip page's weak-signal fallback.
///
/// Shown over the trip page while GPS is too weak to confirm the arrival, or
/// from the "can't see you yet" popup. With `.gear`, one photo of a machine or
/// some weights is checked on the phone with the same Vision check the morning
/// missions use (`VisionSubject.gymGear`). With `.matchGym`, the photo must
/// look like the user's saved gym photo (`GymPhotoReference`). A pass hands the
/// image data to `onVerified` (the coordinator may save a fingerprint from it).
/// The photo is never shown back and never written to disk here: the data is
/// kept in memory only and dropped when a check fails or the view goes away.
///
/// It reuses the mission camera, glass and shutter so it looks and feels like
/// the other camera pages. It owns no decision beyond "did the photo pass".
struct GymPhotoCameraView: View {
    let gymName: String?
    let check: GymSessionCoordinator.GymPhotoCheck
    let onClose: () -> Void
    let onVerified: (Data) -> Void

    @State private var camera = MissionCameraModel()
    @State private var verifier: any MissionVerificationProviding = VisionMissionVerifier()
    @State private var verifyTask: Task<Void, Never>?
    /// The shutter has been pressed and the check has not come back yet.
    @State private var isChecking = false
    /// The last check found no gym gear. Shows the retry line and makes the next shot a retake.
    @State private var hasFailed = false
    @State private var flashOpacity: Double = 0

    private var isReady: Bool { camera.availability == .ready }

    private var canShoot: Bool { isReady && !isChecking && !camera.isCapturing }

    /// What the pill says: the camera being off wins over everything else.
    private var pillText: String {
        switch camera.availability {
        case .permissionDenied, .noCameraFound, .failed:
            return TripCopy.cameraOff
        case .preparing, .ready:
            if isChecking { return TripCopy.cameraChecking }
            switch check {
            case .gear:
                return hasFailed ? TripCopy.cameraFailed : TripCopy.cameraHint
            case .matchGym:
                return hasFailed ? TripCopy.cameraMatchFailed : TripCopy.cameraMatchHint
            }
        }
    }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 0) {
                header
                brackets
                controls
                Color.clear.frame(height: 56)
            }
            .padding(.top, 8)
            .padding(.horizontal, 18)
        }
        .environment(\.colorScheme, .dark)
        .blocksHeroHaptics("gymPhoto")
        .onAppear {
            camera.start { data in check(data) }
        }
        // A failed capture turns the camera off; the check it started will never return.
        .onChange(of: camera.availability) { _, availability in
            if availability != .ready && availability != .preparing { isChecking = false }
        }
        .onDisappear {
            verifyTask?.cancel()
            verifyTask = nil
            camera.stop()
        }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        ZStack {
            Color.black
            if isReady {
                MissionCameraPreview(session: camera.session)
                    .allowsHitTesting(false)
            }
            // Checking dims the frame, the way the missions do while a photo is read.
            Color.black
                .opacity(isChecking ? 0.5 : 0)
                .animation(.easeOut(duration: 0.2), value: isChecking)
                .allowsHitTesting(false)
            Color.white
                .opacity(flashOpacity)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .missionGlass(in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            // Always live: a capture that fails mid-check must never trap the user here.
            // Leaving cancels the check (onDisappear).
            .accessibilityLabel("close")

            VStack(spacing: 2) {
                Text(TripCopy.cameraTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let gymName {
                    Text(gymName)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)

            Color.clear.frame(width: 44, height: 44)
        }
        .frame(height: 44)
    }

    // MARK: Frame

    /// Four corner brackets around the aiming area, and a faint wash while checking.
    private var brackets: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.14))
                .opacity(isChecking ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isChecking)
            ForEach(0..<4, id: \.self) { corner in
                GymPhotoBracket()
                    .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .butt))
                    .frame(width: 30, height: 30)
                    .rotationEffect(.degrees(Double(corner) * 90))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: corner))
            }
        }
        .padding(.horizontal, 36 - 18)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    /// Corner 0 is top-left, then clockwise.
    private static func alignment(for corner: Int) -> Alignment {
        switch corner {
        case 0: .topLeading
        case 1: .topTrailing
        case 2: .bottomTrailing
        default: .bottomLeading
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 16) {
            pill
            Button {
                shutter()
            } label: {
                Color.clear.frame(width: 78, height: 78)
            }
            .buttonStyle(MissionShutterStyle(scale: 1))
            .disabled(!canShoot)
            .opacity(canShoot ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: canShoot)
            .accessibilityLabel("take the photo")
        }
        .frame(maxWidth: .infinity)
    }

    private var pill: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 10) {
            if isChecking {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Color.white)
                    .scaleEffect(0.8)
                    .frame(width: 16, height: 16)
            } else {
                Circle()
                    .fill(Color.white.opacity(0.6))
                    .frame(width: 8, height: 8)
            }
            Text(pillText)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(minHeight: 36)
        .missionGlass(in: shape)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private func shutter() {
        guard canShoot else { return }
        // A retake already gets its tap from the camera's own capture.
        if !hasFailed { Haptics.medium() }
        isChecking = true
        fireFlash()
        camera.capture()
    }

    /// White at 0.9 straight away, then out over 0.2 s.
    private func fireFlash() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { flashOpacity = 0.9 }
        Task {
            try? await Task.sleep(for: .milliseconds(40))
            withAnimation(.easeOut(duration: 0.2)) { flashOpacity = 0 }
        }
    }

    /// The capture came back. The data lives only inside this check and is gone after it.
    private func check(_ imageData: Data) {
        verifyTask?.cancel()
        let check = self.check
        let verifier = self.verifier
        verifyTask = Task {
            let passed: Bool
            switch check {
            case .gear:
                let result = await verifier.verify(imageData: imageData, subject: .gymGear)
                passed = result.status == .verified
            case .matchGym(let gymID):
                passed = await GymPhotoReference.matches(imageData: imageData, gymID: gymID)
            }
            guard !Task.isCancelled else { return }
            if passed {
                // The coordinator's confirmation plays the success haptic.
                onVerified(imageData)
            } else {
                hasFailed = true
                isChecking = false
            }
        }
    }
}

/// One corner bracket: an L with a rounded outer corner, drawn for the top-left.
/// The other corners rotate it.
private struct GymPhotoBracket: Shape {
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 8
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(
            center: CGPoint(x: rect.minX + radius, y: rect.minY + radius),
            radius: radius,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
