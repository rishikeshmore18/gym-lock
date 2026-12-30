import SwiftUI
import UIKit

/// The name, and then the greeting: the typed name leaves its box, grows and
/// lights up letter by letter.
struct OBNamePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var text = ""
    @FocusState private var isFocused: Bool
    /// Set once the greeting starts.
    @State private var greetName: String?
    @State private var fieldFrame: CGRect = .zero
    @State private var bigFrame: CGRect = .zero
    @State private var lineFrame: CGRect = .zero
    @State private var isBigShown = false
    @State private var isFlown = false
    @State private var isRising = false
    @State private var isDimmed = false
    @State private var litCount = 0
    @State private var canSkip = false

    private static let limit = 20
    private var isGreeting: Bool { greetName != nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            OBPageBody {
                OBEcho(text: "Let’s make it yours.")
                    .modifier(OBNameLift(isGone: isGreeting, index: 0))
                    .obAnchor(.hang)
                OBHeadline("First, what should we call you?", item: 1)
                    .modifier(OBNameLift(isGone: isGreeting, index: 1))
                field
                    .obItem(2)
                    .modifier(OBNameLift(isGone: isGreeting, index: 2))
                    .padding(.top, m.r(2.4))
            }
            if let greetName { greeting(greetName) }
            if canSkip {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { leave() }
                    .accessibilityHidden(true)
            }
        }
        .onAppear { text = flow.answers.name }
        .onChange(of: text) { _, new in typed(new) }
        .onChange(of: flow.signal) { _, signal in
            if signal?.kind == .greet, !layer.isLeaving { greet() }
        }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { isFocused = false }
        }
        .task {
            // The page has landed by then.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, !layer.isLeaving, !isGreeting else { return }
            isFocused = true
        }
        .task(id: greetName) { await play() }
        .task(id: greetName) {
            guard greetName != nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, !layer.isLeaving else { return }
            canSkip = true
        }
    }

    // MARK: The field

    private var field: some View {
        let size = max(16, m.r(2.2))
        let shape = RoundedRectangle(cornerRadius: m.r(1.6), style: .continuous)
        return TextField(
            "",
            text: $text,
            prompt: Text("Your name").font(.ob(size, 500)).foregroundStyle(tone.tertiary)
        )
        .font(.ob(size, 600))
        .foregroundStyle(isBigShown ? Color.clear : tone.text)
        .tint(tone.text)
        .textContentType(.givenName)
        .textInputAutocapitalization(.words)
        .autocorrectionDisabled()
        .submitLabel(.next)
        .focused($isFocused)
        .onSubmit { submit() }
        .accessibilityLabel("Your name")
        .frame(height: m.r(6))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
            if !isGreeting { fieldFrame = frame }
        }
        .padding(.horizontal, m.r(1.8))
        .background(tone.fill, in: shape)
        .overlay { shape.strokeBorder(tone.hairline, lineWidth: 1) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }

    private func typed(_ new: String) {
        guard !isGreeting else { return }
        if new.count > Self.limit {
            text = String(new.prefix(Self.limit))
            return
        }
        flow.answers.name = new
    }

    private func submit() {
        guard !isGreeting, !flow.answers.trimmedName.isEmpty else { return }
        OBFeedback.tap()
        flow.send(.greet)
    }

    private func greet() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isGreeting else { return }
        flow.answers.name = name
        flow.isPlayingText = true
        isFocused = false
        greetName = name
        OBFeedback.soft()
        UIAccessibility.post(notification: .announcement, argument: "Nice to meet you, \(name).")
    }

    // MARK: The greeting

    /// One letter at a time only where letters stand alone. Other scripts
    /// join theirs, so the name lights up whole.
    private func pieces(_ name: String) -> [String] {
        let apart = "^[\\p{Latin}\\p{Greek}\\p{Cyrillic}\\p{M}\\s'’.\\-]+$"
        guard name.range(of: apart, options: .regularExpression) != nil else { return [name + "."] }
        return (name.precomposedStringWithCanonicalMapping + ".").map { String($0) }
    }

    /// 7.6 units, or smaller so that the whole name fits the width.
    private func bigSize(_ parts: [String], width: CGFloat) -> CGFloat {
        let wanted = m.r(7.6)
        var total: CGFloat = 0
        for part in parts {
            total += OBType.width(part, size: wanted, weight: 750, tracking: -0.045 * wanted)
        }
        guard total > width, total > 0 else { return wanted }
        return wanted * width / total * 0.985
    }

    private func greeting(_ name: String) -> some View {
        let width = m.column - m.r(3.8)
        let parts = pieces(name)
        return VStack(alignment: .leading, spacing: 0) {
            niceLine
            bigName(parts, size: bigSize(parts, width: width))
                .padding(.top, m.r(0.4))
        }
        .foregroundStyle(tone.text)
        .frame(width: width, alignment: .leading)
        .padding(.leading, m.columnInset + m.r(1.9))
        .padding(.top, m.safeTop + m.r(21))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nice to meet you, \(name).")
    }

    private var niceLine: some View {
        let size = m.r(2.9)
        let words = ["Nice ", "to ", "meet ", "you,"]
        return HStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(.ob(size, 650))
                    .tracking(-0.025 * size)
                    .fixedSize()
                    .opacity(isRising ? 1 : 0)
                    .offset(y: isRising || calm ? 0 : m.px(26))
                    .animation(.ob(0.55, delay: 0.33 + Double(index) * 0.075, calm: calm), value: isRising)
            }
        }
        .frame(height: size * 1.2)
        // The flying copy takes over at once.
        .opacity(layer.isLeaving && flow.flyer != nil ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
            if !layer.isLeaving { lineFrame = frame }
        }
    }

    private func bigName(_ parts: [String], size: CGFloat) -> some View {
        let scale: CGFloat = max(16, m.r(2.2)) / max(size, 1)
        let isHome = isFlown || calm
        let x: CGFloat = isHome ? 0 : fieldFrame.minX - bigFrame.minX
        let y: CGFloat = isHome ? 0 : fieldFrame.midY - bigFrame.minY - bigFrame.height * scale / 2
        return HStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                letter(part, index: index, size: size)
            }
        }
        .fixedSize()
        .frame(height: size * 1.12)
        .scaleEffect(isHome ? 1 : scale, anchor: .topLeading)
        .offset(x: x, y: y)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
            bigFrame = frame
        }
        .opacity(isBigShown ? 1 : 0)
        .offset(y: layer.isLeaving && !calm ? -m.px(18) : 0)
        .opacity(layer.isLeaving ? 0 : 1)
        .animation(.ob(0.3), value: layer.isLeaving)
    }

    private func letter(_ part: String, index: Int, size: CGFloat) -> some View {
        let isLit = index < litCount
        let unit = m.px(1)
        return Text(part)
            .font(.ob(size, 750))
            .tracking(-0.045 * size)
            .fixedSize()
            .opacity(isDimmed && !isLit ? 0.34 : 1)
            .animation(.ob(isLit ? 0.28 : 0.3), value: isDimmed && !isLit)
            .keyframeAnimator(initialValue: OBNameKick(), trigger: isLit) { view, kick in
                view
                    .scaleEffect(kick.scale, anchor: UnitPoint(x: 0.5, y: 0.9))
                    .offset(y: kick.lift * unit)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.055, duration: 0.08)
                    SpringKeyframe(1, duration: 0.42, spring: Spring(response: 0.42, dampingRatio: 0.5))
                }
                KeyframeTrack(\.lift) {
                    CubicKeyframe(-5.5, duration: 0.08)
                    SpringKeyframe(0, duration: 0.42, spring: Spring(response: 0.42, dampingRatio: 0.5))
                }
            }
    }

    private func play() async {
        guard let name = greetName else { return }
        // One frame, so the big name is measured where it will end up.
        guard await pause(32) else { return }
        if calm {
            isRising = true
            withAnimation(.ob(0.4)) { isBigShown = true }
            guard await pause(1500) else { return }
            leave()
            return
        }
        isBigShown = true
        guard await pause(16) else { return }
        withAnimation(.ob(0.68, 0.86, delay: 0.06)) { isFlown = true }
        isRising = true
        // The dial turns with it, like a lock that knows you.
        flow.dial.spring([.angle: flow.dial[.angle] - 150], 1.5, 0.8)

        guard await pause(80) else { return }
        isDimmed = true
        guard await pause(640) else { return }

        let parts = pieces(name)
        let count = parts.count
        let step = min(62, 620 / max(count, 1))
        for index in parts.indices {
            if index > 0 {
                guard await pause(step) else { return }
            }
            litCount = index + 1
            if parts[index].trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if index == count - 1 {
                OBFeedback.success()
            } else {
                OBFeedback.soft()
                OBSound.light.play()
            }
        }
        let rest = min(62 * count, 620) + 1150 - step * (count - 1)
        guard await pause(max(rest, 0)) else { return }
        leave()
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled && !layer.isLeaving && flow.page == .name
    }

    /// On to the next question; the greeting becomes the quiet line over it.
    private func leave() {
        guard let name = greetName, !layer.isLeaving, flow.page == .name else { return }
        var flyer: OBFlyer?
        if lineFrame.width > 0 {
            let fromSize = m.r(2.9)
            let toSize = m.r(1.6)
            let height = m.r(2.2) * fromSize / toSize
            flyer = OBFlyer(
                text: "Nice to meet you, \(name).",
                from: CGRect(x: lineFrame.minX, y: lineFrame.midY - height / 2, width: lineFrame.width, height: height),
                fromSize: fromSize,
                toSize: toSize,
                weight: 400,
                target: .echo,
                opacity: 0.5
            )
        }
        canSkip = false
        flow.go(.life, flying: flyer)
    }
}

nonisolated private struct OBNameKick {
    var scale: CGFloat = 1
    var lift: CGFloat = 0
}

/// The page clears away under the name, one part after another.
private struct OBNameLift: ViewModifier {
    let isGone: Bool
    let index: Int

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    func body(content: Content) -> some View {
        content
            .opacity(isGone ? 0 : 1)
            .offset(y: isGone && !calm ? -m.px(22) : 0)
            .animation(.ob(0.32, delay: Double(index) * 0.025), value: isGone)
    }
}
