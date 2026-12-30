@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// The camera hardware for the message, on its own queue.
///
/// Every call returns at once and every answer comes back as an `Event`. The
/// page believes only the events: a recording has begun when the camera says
/// so, not when the button was pressed.
nonisolated final class OBMessageCamera: NSObject, @unchecked Sendable {
    enum Event: Sendable {
        /// The session is up. A picture may still take a moment.
        case running(hasSound: Bool)
        case noCamera
        case failed
        /// Another app or a call has the camera.
        case interrupted
        case began
        /// Over, however it ended. No file when nothing usable was written.
        case ended(URL?, seconds: Double)
    }

    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "app.gymlock.message-camera", qos: .userInitiated)
    private let movie = AVCaptureMovieFileOutput()
    private let send: @Sendable (Event) -> Void
    // Everything below is touched on `queue` only.
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var hasSound = false
    private var isBuilt = false
    private var isWanted = false
    private var observers: [NSObjectProtocol] = []
    private var savedAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    init(send: @escaping @Sendable (Event) -> Void) {
        self.send = send
        super.init()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: On and off

    func start() {
        queue.async { [self] in
            isWanted = true
            guard build() else { return }
            if !session.isRunning {
                rememberAudio()
                session.startRunning()
            }
            guard isWanted else { return turnOff() }
            send(session.isRunning ? .running(hasSound: hasSound) : .failed)
        }
    }

    /// Lets go of the camera and the sound, then calls back on the main actor.
    func stop(then done: (@MainActor @Sendable () -> Void)? = nil) {
        queue.async { [self] in
            isWanted = false
            turnOff()
            if let done { Task { @MainActor in done() } }
        }
    }

    private func turnOff() {
        if movie.isRecording { movie.stopRecording() }
        if session.isRunning { session.stopRunning() }
        giveAudioBack()
    }

    private func build() -> Bool {
        if isBuilt { return true }
        guard let camera = Self.selfieCamera() else {
            send(.noCamera)
            return false
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high

        guard let picture = try? AVCaptureDeviceInput(device: camera), session.canAddInput(picture) else {
            send(.failed)
            return false
        }
        session.addInput(picture)
        // Not every front camera has 1080p with every preset.
        if !session.canSetSessionPreset(session.sessionPreset) { session.sessionPreset = .high }

        // A message without sound is still worth keeping.
        hasSound = false
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let microphone = AVCaptureDevice.default(for: .audio),
           let sound = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(sound) {
            session.addInput(sound)
            hasSound = true
        }

        guard session.canAddOutput(movie) else {
            send(.failed)
            return false
        }
        session.addOutput(movie)
        device = camera
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        isBuilt = true
        watch()
        return true
    }

    private static func selfieCamera() -> AVCaptureDevice? {
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTrueDepthCamera, .builtInUltraWideCamera]
        for kind in kinds {
            if let camera = AVCaptureDevice.default(kind, for: .video, position: .front) { return camera }
        }
        return AVCaptureDevice.default(for: .video)
    }

    private func watch() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
                self?.send(.interrupted)
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
                self?.resume()
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                // iOS restarted its media service: start again. Anything else is told.
                if error?.code == .mediaServicesWereReset { self?.resume() } else { self?.send(.failed) }
            },
        ]
    }

    private func resume() {
        queue.async { [self] in
            guard isWanted, isBuilt else { return }
            if !session.isRunning { session.startRunning() }
            send(session.isRunning ? .running(hasSound: hasSound) : .failed)
        }
    }

    // MARK: Sound

    private func rememberAudio() {
        let audio = AVAudioSession.sharedInstance()
        if savedAudio == nil { savedAudio = (audio.category, audio.mode, audio.categoryOptions) }
        // Without this the phone goes silent and still while the microphone is on.
        try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
    }

    private func giveAudioBack() {
        guard let saved = savedAudio else { return }
        savedAudio = nil
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(saved.0, mode: saved.1, options: saved.2)
    }

    // MARK: Recording

    func record(upTo seconds: Double) {
        queue.async { [self] in
            guard session.isRunning, !movie.isRecording,
                  let connection = movie.connection(with: .video), connection.isActive, connection.isEnabled
            else { return send(.ended(nil, seconds: 0)) }
            // Without this the clip is saved the way the sensor lies, on its side.
            let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            movie.maxRecordedDuration = CMTime(seconds: seconds, preferredTimescale: 600)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("message-\(UUID().uuidString).mov")
            movie.startRecording(to: url, recordingDelegate: self)
        }
    }

    func finish() {
        queue.async { [self] in
            if movie.isRecording { movie.stopRecording() }
        }
    }
}

nonisolated extension OBMessageCamera: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        send(.began)
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo url: URL,
        from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        // Reaching the longest length, a call, or a full phone all report an
        // error, and still leave a good file. iOS says which.
        let isGood = error == nil
            || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        guard isGood, FileManager.default.fileExists(atPath: url.path) else {
            try? FileManager.default.removeItem(at: url)
            return send(.ended(nil, seconds: 0))
        }
        let length = output.recordedDuration.seconds
        send(.ended(url, seconds: length.isFinite ? length : 0))
    }
}

// MARK: - The live picture

/// The camera's picture. Says when a real picture arrives, and when it stops.
struct OBCameraView: UIViewRepresentable {
    let session: AVCaptureSession
    let onPicture: (Bool) -> Void

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
        var onPicture: (Bool) -> Void = { _ in }
        private var pictureWatch: NSKeyValueObservation?
        private var angleWatch: NSKeyValueObservation?
        private var rotation: AVCaptureDevice.RotationCoordinator?

        func show(_ session: AVCaptureSession) {
            guard let preview, preview.session !== session else { return }
            preview.videoGravity = .resizeAspectFill
            preview.session = session
            pictureWatch = preview.observe(\.isPreviewing, options: [.initial, .new]) { [weak self] layer, _ in
                let hasPicture = layer.isPreviewing
                Task { @MainActor [weak self] in self?.pictureChanged(hasPicture) }
            }
        }

        private func pictureChanged(_ hasPicture: Bool) {
            if hasPicture { level() }
            onPicture(hasPicture)
        }

        /// Keeps the picture upright, also on an iPad that is turned.
        private func level() {
            guard rotation == nil, let preview,
                  let device = preview.session?.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first(where: { $0.hasMediaType(.video) })
            else { return }
            let new = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            rotation = new
            angleWatch = new.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                Task { @MainActor [weak self] in
                    guard let connection = self?.preview?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                }
            }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        view.onPicture = onPicture
        view.show(session)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.onPicture = onPicture
        view.show(session)
    }
}
