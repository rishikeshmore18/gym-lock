import SwiftUI
import UIKit

/// Their reason in their own words. On "That’s it" the words lift out of the
/// box, land large and light up one by one.
struct OBDeeperPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var text = ""
    @FocusState private var isFocused: Bool
    /// The text fades in again when a ready sentence fills it.
    @State private var fieldOpacity: Double = 1
    @State private var fieldFrame: CGRect = .zero
    /// Set once the words start to move.
    @State private var tell: OBTell?
    @State private var isTelling = false
    @State private var isFlown = false
    @State private var litCount = 0
    @State private var canSkip = false

    private static let limit = 60

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture { isFocused = false }
                .accessibilityHidden(true)
            column
            if let tell { words(tell) }
            if canSkip {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { leave() }
                    .accessibilityHidden(true)
            }
        }
        .onAppear { text = flow.answers.reason }
        .onChange(of: text) { old, new in typed(old, new) }
        .onChange(of: flow.signal) { _, signal in
            if signal?.kind == .tell, !layer.isLeaving { start() }
        }
        .onChange(of: layer.isLeaving) { _, isLeaving in
            if isLeaving { isFocused = false }
        }
        .task(id: isTelling) { await play() }
        .task(id: isTelling) {
            guard isTelling else { return }
            try? await Task.sleep(for: .milliseconds(calm ? 1000 : 1090))
            guard !Task.isCancelled, !layer.isLeaving else { return }
            canSkip = true
        }
    }

    private var column: some View {
        let isGone = tell != nil
        return OBPageBody {
            OBEcho(text: flow.answers.why?.title ?? "")
                .modifier(OBDeeperLift(isGone: isGone, index: 0))
                .obAnchor(.hang)
            OBHeadline("If you stayed consistent, what would change?", item: 0)
                .modifier(OBDeeperLift(isGone: isGone, index: 1))
            field
                .obItem(1)
                .modifier(OBDeeperLift(isGone: isGone, index: 2))
                .padding(.top, m.r(2.4))
            counter
                .modifier(OBDeeperLift(isGone: isGone, index: 3))
            chips
                .modifier(OBDeeperLift(isGone: isGone, index: 4))
                .padding(.top, m.r(1.6))
        }
    }

    // MARK: The box

    private var fieldSize: CGFloat { max(16, m.r(2.1)) }

    private var field: some View {
        let size = fieldSize
        let shape = RoundedRectangle(cornerRadius: m.r(1.6), style: .continuous)
        let spacing = max(0, size * 1.3 - OBType.uiFont(size, 600).lineHeight)
        return TextField(
            "",
            text: $text,
            prompt: Text("In your own words").font(.ob(size, 500)).foregroundStyle(tone.tertiary),
            axis: .vertical
        )
        .lineLimit(1...3)
        .lineSpacing(spacing)
        .font(.ob(size, 600))
        .foregroundStyle(tell == nil ? tone.text : Color.clear)
        .tint(tone.text)
        .submitLabel(.done)
        .focused($isFocused)
        .onSubmit { submit() }
        .accessibilityLabel("In your own words")
        .opacity(fieldOpacity)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
            if tell == nil { fieldFrame = frame }
        }
        .padding(.top, m.r(1.6))
        .padding(.horizontal, m.r(1.8))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: m.r(10), alignment: .top)
        .background(tone.fill, in: shape)
        .overlay { shape.strokeBorder(tone.hairline, lineWidth: 1) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }

    private var counter: some View {
        Text(text.count > 44 ? "\(Self.limit - text.count) left" : "")
            .font(.ob(m.r(1.3), 500))
            .foregroundStyle(tone.tertiary)
            .monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: m.r(1.8), maxHeight: m.r(1.8), alignment: .trailing)
            .padding(.top, m.r(0.6))
    }

    private var chips: some View {
        let starters = (flow.answers.why ?? .promise).starters
        let isHidden = flow.keyboardHeight > 0
        return VStack(alignment: .leading, spacing: m.r(0.8)) {
            ForEach(Array(starters.enumerated()), id: \.offset) { index, starter in
                chip(starter)
                    .obItem(2 + index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        .animation(.ob(0.3), value: isHidden)
    }

    private func chip(_ starter: String) -> some View {
        Button {
            fill(starter)
        } label: {
            Text(starter)
                .font(.ob(m.r(1.5), 500))
                .foregroundStyle(tone.text)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, m.r(1.5))
                .padding(.vertical, m.r(1.15))
                .frame(minHeight: 44)
                .background(tone.fill, in: .rect(cornerRadius: m.r(2.4), style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(OBPressStyle())
    }

    private func fill(_ starter: String) {
        guard tell == nil else { return }
        OBFeedback.select()
        fieldOpacity = 0
        text = starter
        withAnimation(.ob(0.3)) { fieldOpacity = 1 }
    }

    private func typed(_ old: String, _ new: String) {
        guard tell == nil else { return }
        if new.contains("\n") {
            // One new break and nothing else is the return key, which means done.
            let isReturn = new.count == old.count + 1
            text = new.replacingOccurrences(of: "\n", with: isReturn ? "" : " ")
            if isReturn { submit() }
            return
        }
        if new.count > Self.limit {
            text = String(new.prefix(Self.limit))
            return
        }
        flow.answers.reason = new
    }

    private func submit() {
        guard !isTelling, OBFlow.isReason(flow.answers.reason) else { return }
        OBFeedback.tap()
        flow.send(.tell)
    }

    // MARK: Telling it

    /// Spaces collapsed and a full stop added.
    private static func clean(_ raw: String) -> String {
        var result = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard result.count >= 3 else { return result }
        if let last = result.last, !".!?".contains(last), result.count < limit { result += "." }
        return result
    }

    private func start() {
        guard !isTelling else { return }
        let reason = Self.clean(text)
        guard reason.count >= 3 else { return }
        flow.answers.reason = reason
        flow.isPlayingText = true
        isFocused = false
        isTelling = true
    }

    /// Where every word is now, in the box, and where it goes.
    private func layout(_ reason: String) -> OBTell {
        let words = reason.split(separator: " ").map { String($0) }
        let width: CGFloat = m.column - m.r(5.2)
        let fromSize = fieldSize
        let toSize = OBWords.fittedSize(
            reason, size: m.r(3.7), minimum: m.r(2.4), weight: 700,
            tracking: -0.028, width: width, maxLines: 3
        )
        let origin = CGPoint(x: m.columnInset + m.r(2.6), y: m.safeTop + m.r(19) + m.r(1.7 * 1.2) + m.r(1))
        let fromLine: CGFloat = fromSize * 1.3
        let toLine: CGFloat = toSize * 1.07
        // The two lines differ in height, so the words are matched by centre.
        let inset: CGFloat = (fromLine - fromSize * 1.07) / 2
        let from = places(
            words, size: fromSize, weight: 600, tracking: 0, width: fieldFrame.width,
            lineHeight: fromLine, isBalanced: false,
            origin: CGPoint(x: fieldFrame.minX, y: fieldFrame.minY + inset)
        )
        let to = places(
            words, size: toSize, weight: 700, tracking: -0.028 * toSize, width: width,
            lineHeight: toLine, isBalanced: true, origin: origin
        )
        let height = (to.map(\.y).max() ?? origin.y) - origin.y + toLine
        return OBTell(
            reason: reason, words: words, from: from, to: to,
            fromSize: fromSize, toSize: toSize,
            block: CGRect(x: origin.x, y: origin.y, width: width, height: height)
        )
    }

    private func places(
        _ words: [String], size: CGFloat, weight: CGFloat, tracking: CGFloat, width: CGFloat,
        lineHeight: CGFloat, isBalanced: Bool, origin: CGPoint
    ) -> [CGPoint] {
        let widths: [CGFloat] = words.map { OBType.width($0, size: size, weight: weight, tracking: tracking) }
        let space = OBType.width(" ", size: size, weight: weight, tracking: tracking)
        let lines = OBWords.breakLines(
            widths: widths, forced: words.map { _ in false }, space: space,
            available: width, isBalanced: isBalanced
        )
        var result: [CGPoint] = []
        for (row, line) in lines.enumerated() {
            var x = origin.x
            for index in line {
                result.append(CGPoint(x: x, y: origin.y + CGFloat(row) * lineHeight))
                x += widths[index] + space
            }
        }
        return result
    }

    private func words(_ tell: OBTell) -> some View {
        let isLeaving = layer.isLeaving
        return ZStack(alignment: .topLeading) {
            Text("In your words:")
                .font(.ob(m.r(1.7), 550))
                .foregroundStyle(Color.white.opacity(0.6))
                .opacity(isFlown ? 1 : 0)
                .offset(y: isFlown || calm ? 0 : m.px(14))
                .animation(.ob(0.5, delay: 0.42, calm: calm), value: isFlown)
                .offset(y: isLeaving && !calm ? -m.px(16) : 0)
                .opacity(isLeaving ? 0 : 1)
                .animation(.ob(0.3), value: isLeaving)
                .offset(x: tell.block.minX, y: m.safeTop + m.r(19))
            ForEach(tell.words.indices, id: \.self) { index in
                word(tell, index: index)
            }
            // The flying headline takes over at once.
            .opacity(isLeaving ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In your words: \(tell.reason)")
    }

    private func word(_ tell: OBTell, index: Int) -> some View {
        let isLit = index < litCount
        let isHome = isFlown || calm
        let scale: CGFloat = tell.fromSize / max(tell.toSize, 1)
        let from = index < tell.from.count ? tell.from[index] : .zero
        let to = index < tell.to.count ? tell.to[index] : .zero
        let shade: Double = calm ? (isFlown ? 1 : 0) : (isFlown && !isLit ? 0.36 : 1)
        let unit = m.px(1)
        let delay = 0.06 + Double(index) * 0.026
        return Text(tell.words[index])
            .font(.ob(tell.toSize, 700))
            .tracking(-0.028 * tell.toSize)
            .foregroundStyle(tone.text)
            .fixedSize()
            .frame(height: tell.toSize * 1.07)
            .opacity(shade)
            .animation(.ob(0.4, 0.55), value: isLit)
            .keyframeAnimator(initialValue: CGFloat(0), trigger: isLit) { view, lift in
                view.offset(y: lift * unit)
            } keyframes: { _ in
                CubicKeyframe(CGFloat(-4), duration: 0.08)
                SpringKeyframe(CGFloat(0), duration: 0.4, spring: Spring(response: 0.4, dampingRatio: 0.55))
            }
            .scaleEffect(isHome ? 1 : scale, anchor: .topLeading)
            .offset(x: isHome ? to.x : from.x, y: isHome ? to.y : from.y)
            .animation(calm ? .ob(0.4) : .ob(0.66, 0.86, delay: delay), value: isFlown)
    }

    private func play() async {
        guard isTelling else { return }
        if !calm {
            guard await pause(90) else { return }
        }
        let made = layout(flow.answers.reason)
        tell = made
        OBFeedback.soft()
        UIAccessibility.post(notification: .announcement, argument: "In your words: \(made.reason)")
        // One frame with the words still in the box.
        guard await pause(16) else { return }
        isFlown = true
        if calm {
            guard await pause(1500) else { return }
            leave()
            return
        }
        flow.dial.spring([.angle: flow.dial[.angle] - 120], 1.5, 0.8)

        guard await pause(860) else { return }
        let count = made.words.count
        let step = min(110, 900 / max(count, 1))
        for index in 0..<count {
            if index > 0 {
                guard await pause(step) else { return }
            }
            litCount = index + 1
            if index == count - 1 { OBFeedback.success() } else { OBFeedback.tap() }
        }
        let rest = min(110 * count, 900) + 1300 - step * (count - 1)
        guard await pause(max(rest, 0)) else { return }
        leave()
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled && !layer.isLeaving && flow.page == .deeper
    }

    private func leave() {
        guard let tell, !layer.isLeaving, flow.page == .deeper else { return }
        let style = OBReflectPage.reasonStyle
        let size = OBWords.fittedSize(
            tell.reason, size: m.r(style.size), minimum: m.r(style.minimumSize), weight: style.weight,
            tracking: style.tracking, width: tell.block.width, maxLines: style.maxLines
        )
        let flyer = OBFlyer(
            text: tell.reason,
            from: tell.block,
            fromSize: tell.toSize,
            toSize: size,
            weight: style.weight,
            target: .reason,
            style: style,
            opacity: 1
        )
        canSkip = false
        flow.go(.reflect, flying: flyer)
    }
}

/// The sentence on its way: every word's place before and after.
private struct OBTell {
    var reason: String
    var words: [String]
    var from: [CGPoint]
    var to: [CGPoint]
    var fromSize: CGFloat
    var toSize: CGFloat
    var block: CGRect
}

/// The page clears away under the words, one part after another.
private struct OBDeeperLift: ViewModifier {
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
