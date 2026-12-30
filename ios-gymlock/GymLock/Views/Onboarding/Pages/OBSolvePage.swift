import SwiftUI
import UIKit

/// How it works, in three tiles: the alarm rings, the apps lock, the gym
/// unlocks them.
struct OBSolvePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    /// How many tiles and links are in.
    @State private var tiles = 0
    @State private var links = 0
    @State private var isLockOpen = true
    @State private var isTickDrawn = false
    @State private var beat = ""
    @State private var hands = OBDriver(0)
    @State private var ring = OBDriver(0)

    var body: some View {
        OBPageBody {
            // Free space: one part above the tiles, four below the line.
            Spacer(minLength: 0)
            chain
                .obAnchor(.chain)
                .padding(.bottom, m.r(2.8))
            line
            ForEach(0..<4, id: \.self) { _ in Spacer(minLength: 0) }
            OBHeadline(
                "Your goals shouldn’t\ndepend on your mood.",
                style: OBTextStyle(size: 3.1, maxLines: 2),
                item: nil
            )
            .obItem(0)
            OBParagraph("Set a gym time. GymLock does the pushing.", item: 1)
                .padding(.top, m.r(1.4))
                .padding(.bottom, m.r(1.6))
        }
        .task { await play() }
    }

    // MARK: Tiles

    private var chain: some View {
        HStack(spacing: 0) {
            tile(0) { clock }
            link(0)
            tile(1) { OBLockView(isOpen: isLockOpen, size: m.r(4.6), color: OBTone.inkColor) }
            link(1)
            tile(2) { pin }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func tile<Art: View>(_ index: Int, @ViewBuilder art: () -> Art) -> some View {
        let isIn = tiles > index
        let drawing = art()
        return RoundedRectangle(cornerRadius: m.r(2.2), style: .continuous)
            .fill(Color.white)
            .frame(width: m.r(8.4), height: m.r(8.4))
            .overlay { drawing }
            .scaleEffect(isIn || calm ? 1 : 0.9)
            .opacity(isIn ? 1 : index == 0 ? 0 : 0.22)
            .animation(.ob(0.4, calm: calm), value: isIn)
    }

    private func link(_ index: Int) -> some View {
        let isDrawn = links > index
        return Color.white.opacity(0.2)
            .overlay {
                Color.white
                    .scaleEffect(x: isDrawn ? 1 : 0, anchor: .leading)
                    .animation(.ob(0.35), value: isDrawn)
            }
            .frame(width: m.r(3), height: m.r(0.4))
    }

    // MARK: Drawings, in the prototype's 48 point box

    private var clock: some View {
        let size = m.r(4.6)
        let p = ring.value
        let shake = sin(p * 34) * 9 * (1 - p)
        let pivot = UnitPoint(x: 0.5, y: 26.0 / 48.0)
        return ZStack {
            stroked("M8 26a16 16 0 1 0 32 0a16 16 0 1 0-32 0M7 13l6-6M41 13l-6-6", width: 3.6)
            stroked("M24 26v-7", width: 3.6)
                .rotationEffect(.degrees(hands.value * 210), anchor: pivot)
            stroked("M24 26V15", width: 3.6)
                .rotationEffect(.degrees(hands.value * 1080), anchor: pivot)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(shake), anchor: pivot)
    }

    private var pin: some View {
        let size = m.r(4.6)
        let drop = scaled("M24 44S9 31 9 19a15 15 0 0 1 30 0c0 12-15 25-15 25z")
        return ZStack {
            drop.fill(OBTone.inkColor)
            drop.stroke(OBTone.inkColor, style: pen(3.8))
            scaled("m17 19.500 5 5 9.500-10")
                .trim(from: 0, to: isTickDrawn ? 1 : 0)
                .stroke(Color.white, style: pen(3.8))
                .opacity(isTickDrawn ? 1 : 0)
                .animation(.ob(0.5, delay: 0.2), value: isTickDrawn)
        }
        .frame(width: size, height: size)
    }

    private func scaled(_ data: String) -> Path {
        let unit = m.r(4.6) / 48
        return OBSVGPath.path(data).applying(CGAffineTransform(scaleX: unit, y: unit))
    }

    private func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width * m.r(4.6) / 48, lineCap: .round, lineJoin: .round)
    }

    private func stroked(_ data: String, width: CGFloat) -> some View {
        scaled(data).stroke(OBTone.inkColor, style: pen(width))
    }

    // MARK: The changing line

    private var swap: AnyTransition {
        guard !calm else { return .opacity }
        return .asymmetric(
            insertion: AnyTransition.offset(y: m.px(14)).combined(with: .opacity).animation(.ob(0.36, delay: 0.09)),
            removal: AnyTransition.offset(y: m.px(-14)).combined(with: .opacity).animation(.ob(0.3))
        )
    }

    private var line: some View {
        ZStack {
            Color.clear
            if !beat.isEmpty {
                Text(beat)
                    .font(.ob(m.r(1.8), 600))
                    .foregroundStyle(tone.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .id(beat)
                    .transition(swap)
            }
        }
        .frame(height: m.r(2.6))
        .animation(.ob(0.36), value: beat)
    }

    // MARK: Timeline

    private func play() async {
        hands.isCalm = calm
        ring.isCalm = calm

        guard await pause(320) else { return }
        tiles = 1
        hands.spring(to: 1, 0.8)

        guard await pause(620) else { return }
        if calm { ring.set(1) } else { ring.spring(to: 1, 0.9) }
        OBFeedback.medium()
        OBSound.notch.play()
        say("Your alarm rings.")

        guard await pause(950) else { return }
        links = 1
        guard await pause(180) else { return }
        tiles = 2
        isLockOpen = false
        guard await pause(220) else { return }
        OBFeedback.lock()
        say("Your apps lock.")

        guard await pause(1050) else { return }
        links = 2
        guard await pause(180) else { return }
        tiles = 3
        isTickDrawn = true
        guard await pause(300) else { return }
        isLockOpen = true
        OBFeedback.unlock()
        say("You reach the gym. They unlock.")
    }

    private func say(_ text: String) {
        beat = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Waits, and says whether this page is still the one on screen.
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled && !layer.isLeaving && flow.page == .solve
    }
}
