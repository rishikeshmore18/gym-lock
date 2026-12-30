import AVFoundation
import Observation
import SwiftUI
import UIKit

/// The offer to leave a message for the day they want to skip.
struct OBVideoPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.scenePhase) private var scenePhase

    @State private var clip = OBClipPlayer()
    @State private var still: UIImage?

    var body: some View {
        OBPageBody {
            frameCard
                .obItem(0)
                .obAnchor(.hang)
                .frame(maxWidth: .infinity)
                .padding(.bottom, m.r(2.4))
            OBHeadline("For the day you want to skip.", item: 1)
            OBParagraph(ask, item: 2)
                .padding(.top, m.r(1.2))
                .padding(.bottom, m.r(1.4))
            privacy
                .obItem(3)
        }
        .task { await loadStill() }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { clip.stop() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { clip.stop() }
        }
        .onChange(of: clip.isPlaying) { _, isPlaying in
            if !isPlaying { clip.stop() }
        }
        .onDisappear { clip.stop() }
    }

    private var ask: String {
        let name = flow.answers.trimmedName
        return name.isEmpty
            ? "Tell your future self why this matters."
            : "\(name), tell your future self why this matters."
    }

    /// The message they left, if it is still on the phone.
    private var message: URL? {
        guard let media = flow.system.store.profile.day0Media, media.kind == .video,
              let url = media.fileURL, FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    private var privacy: some View {
        HStack(spacing: m.r(0.8)) {
            OBIconView(icon: .lock, size: m.r(1.8))
            Text("Stored only on this iPhone. Never uploaded.")
                .font(.ob(m.r(1.45), 400))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(tone.secondary)
    }

    // MARK: The frame

    private var frameCard: some View {
        let url = message
        return ZStack {
            LinearGradient(
                stops: [
                    Gradient.Stop(color: Color(obHex: 0x3A3A3D), location: 0),
                    Gradient.Stop(color: Color(obHex: 0x1B1B1D), location: 0.7),
                ],
                startPoint: UnitPoint(x: 0.37, y: 0),
                endPoint: UnitPoint(x: 0.63, y: 1)
            )
            picture
            corners
            if !clip.isPlaying {
                if url == nil { length } else { playMark }
                caption
            }
        }
        .frame(width: m.r(23))
        .frame(minHeight: m.r(16), maxHeight: m.r(30))
        .clipShape(.rect(cornerRadius: m.r(2.4), style: .continuous))
        .contentShape(.rect)
        .onTapGesture { toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(frameLabel)
        .accessibilityAddTraits(url == nil ? [] : .isButton)
        .accessibilityAction { toggle() }
    }

    private var frameLabel: String {
        if message == nil { return "Video message, up to 30 seconds. \(flow.answers.reason)" }
        return clip.isPlaying ? "Stop your message" : "Play your message"
    }

    @ViewBuilder
    private var picture: some View {
        if let still, message != nil {
            Color.clear
                .overlay { Image(uiImage: still).resizable().scaledToFill() }
                .clipped()
        }
        if clip.isPlaying {
            OBClipView(player: clip.player)
        }
    }

    /// The four camera corners.
    private var corners: some View {
        Canvas { context, size in
            let path = OBSVGPath.path("M18 44V30a12 12 0 0 1 12-12h14M186 18h14a12 12 0 0 1 12 12v14M212 256v14a12 12 0 0 1-12 12h-14M44 282H30a12 12 0 0 1-12-12v-14")
            let stretched = path.applying(CGAffineTransform(scaleX: size.width / 230, y: size.height / 300))
            context.stroke(stretched, with: .color(.white), style: StrokeStyle(lineWidth: 3 * size.width / 230, lineCap: .round))
        }
        .opacity(0.85)
        .allowsHitTesting(false)
    }

    private var length: some View {
        Text("0:30")
            .font(.ob(m.r(1.5), 600))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.top, m.r(3))
            .frame(maxHeight: .infinity, alignment: .top)
    }

    private var playMark: some View {
        let side = m.r(5.6)
        return Color.clear
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    Circle()
                        .fill(Color.white)
                        .overlay {
                            OBIconView(icon: .play, size: m.r(2.6))
                                .foregroundStyle(OBTone.inkColor)
                                .offset(x: m.r(0.15))
                        }
                        .frame(width: side, height: side)
                        .position(x: proxy.size.width / 2, y: proxy.size.height * 0.38)
                }
            }
            .allowsHitTesting(false)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: m.r(0.5)) {
            Text("The next time you want to skip")
                .font(.ob(m.r(1.25), 500))
                .opacity(0.7)
            Text("“\(flow.answers.reason)”")
                .font(.ob(m.r(2.3), 650))
                .tracking(-0.015 * m.r(2.3))
                .lineLimit(4)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, m.r(3.2))
        .padding(.bottom, m.r(3.6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false)
    }

    private func toggle() {
        guard !layer.isLeaving, let url = message else { return }
        OBFeedback.tap()
        if clip.isPlaying { clip.stop() } else { clip.play(url) }
    }

    private func loadStill() async {
        guard let url = message else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        guard let result = try? await generator.image(at: .zero) else { return }
        still = UIImage(cgImage: result.image)
    }
}

// MARK: - Playing the message

/// Plays the message once, with sound, and gives the audio back afterwards.
@Observable
@MainActor
final class OBClipPlayer {
    private(set) var player: AVPlayer?
    private(set) var isPlaying = false

    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var savedSession: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    func play(_ url: URL) {
        stop()
        let session = AVAudioSession.sharedInstance()
        savedSession = (session.category, session.mode, session.categoryOptions)
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)

        let item = AVPlayerItem(url: url)
        let new = AVPlayer(playerItem: item)
        observer = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        player = new
        isPlaying = true
        new.play()
    }

    /// The end: the last picture stays, the sound is given back.
    private func finish() {
        isPlaying = false
        giveBack()
    }

    func pause() {
        player?.pause()
        finish()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player?.pause()
        player = nil
        isPlaying = false
        giveBack()
    }

    private func giveBack() {
        guard let saved = savedSession else { return }
        savedSession = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(saved.0, mode: saved.1, options: saved.2)
    }
}

/// The player's picture, filling whatever frame it is given.
struct OBClipView: UIViewRepresentable {
    let player: AVPlayer?

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        if let layer = view.layer as? AVPlayerLayer {
            layer.videoGravity = .resizeAspectFill
            layer.player = player
        }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if let layer = view.layer as? AVPlayerLayer, layer.player !== player {
            layer.player = player
        }
    }
}
