import SwiftUI
import UIKit

/// Headlines set the way the design sets them: tight lines, balanced breaks,
/// and words that can arrive one after another.
///
/// `Text` can do none of those three, so each word is its own view and this
/// layout puts them on lines.
nonisolated struct OBWordLayout: SwiftUI.Layout {
    var lineHeight: CGFloat
    var space: CGFloat
    var alignment: HorizontalAlignment = .leading
    var isBalanced = true

    nonisolated struct BreakBefore: LayoutValueKey {
        nonisolated static let defaultValue = false
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? .greatestFiniteMagnitude
        let lines = lines(sizes, subviews, width)
        let widest = lines.map { lineWidth($0, sizes) }.max() ?? 0
        let filled = width.isFinite && width < 10_000 ? width : widest
        return CGSize(width: filled, height: CGFloat(lines.count) * lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (row, line) in lines(sizes, subviews, bounds.width).enumerated() {
            let width = lineWidth(line, sizes)
            var x = switch alignment {
            case .center: bounds.midX - width / 2
            case .trailing: bounds.maxX - width
            default: bounds.minX
            }
            let top = bounds.minY + CGFloat(row) * lineHeight
            for index in line {
                let size = sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: top + (lineHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + space
            }
        }
    }

    private func lineWidth(_ line: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        line.reduce(CGFloat(0)) { $0 + sizes[$1].width } + space * CGFloat(max(0, line.count - 1))
    }

    private func lines(_ sizes: [CGSize], _ subviews: LayoutSubviews, _ width: CGFloat) -> [Range<Int>] {
        OBWords.breakLines(
            widths: sizes.map(\.width),
            forced: subviews.map { $0[BreakBefore.self] },
            space: space,
            available: width,
            isBalanced: isBalanced
        )
    }
}

/// The line breaking itself, plain numbers in and out.
nonisolated enum OBWords {
    /// Splits text into words; a line break in the text starts a new line.
    static func split(_ text: String) -> [(word: String, breaks: Bool)] {
        var result: [(String, Bool)] = []
        for (row, line) in text.components(separatedBy: "\n").enumerated() {
            for (index, word) in line.split(separator: " ").enumerated() {
                result.append((String(word), row > 0 && index == 0))
            }
        }
        return result
    }

    static func breakLines(
        widths: [CGFloat],
        forced: [Bool],
        space: CGFloat,
        available: CGFloat,
        isBalanced: Bool
    ) -> [Range<Int>] {
        guard !widths.isEmpty else { return [] }
        var starts = [0]
        for index in widths.indices where index > 0 && forced[index] { starts.append(index) }
        starts.append(widths.count)

        return zip(starts, starts.dropFirst()).flatMap { start, end -> [Range<Int>] in
            let greedy = fill(widths, start..<end, space, available)
            guard isBalanced, greedy.count > 1 else { return greedy }
            // The narrowest width that still gives the same number of lines.
            var low = widths[start..<end].max() ?? 0
            var high = available
            for _ in 0..<12 {
                let middle = (low + high) / 2
                if fill(widths, start..<end, space, middle).count > greedy.count { low = middle } else { high = middle }
            }
            return fill(widths, start..<end, space, high)
        }
    }

    private static func fill(_ widths: [CGFloat], _ range: Range<Int>, _ space: CGFloat, _ available: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var begin = range.lowerBound
        var used: CGFloat = 0
        for index in range {
            let next = index == begin ? widths[index] : used + space + widths[index]
            // Half a point of slack: a word that fits must not wrap by rounding.
            if index > begin, next > available + 0.5 {
                lines.append(begin..<index)
                begin = index
                used = widths[index]
            } else {
                used = next
            }
        }
        lines.append(begin..<range.upperBound)
        return lines
    }

    /// The largest size, from `size` down to `minimum`, that keeps the text on
    /// at most `maxLines` lines.
    static func fittedSize(
        _ text: String,
        size: CGFloat,
        minimum: CGFloat,
        weight: CGFloat,
        tracking: CGFloat,
        width: CGFloat,
        maxLines: Int
    ) -> CGFloat {
        let words = split(text)
        guard !words.isEmpty, width > 0 else { return size }
        var current = size
        while current > minimum {
            let widths = words.map { OBType.width($0.word, size: current, weight: weight, tracking: tracking * current) }
            let space = OBType.width(" ", size: current, weight: weight, tracking: tracking * current)
            let lines = breakLines(widths: widths, forced: words.map(\.breaks), space: space, available: width, isBalanced: false)
            if lines.count <= maxLines, (widths.max() ?? 0) <= width { return current }
            current -= max(0.5, size * 0.03)
        }
        return max(current, minimum)
    }
}

/// How a headline looks. Sizes are design units.
nonisolated struct OBTextStyle: Equatable, Sendable {
    var size: CGFloat
    var weight: CGFloat = 700
    /// Tracking as a share of the size, as CSS writes it.
    var tracking: CGFloat = -0.028
    var lineHeight: CGFloat = 1.07
    var alignment: HorizontalAlignment = .leading
    var maxLines = 3
    var minimumSize: CGFloat = 1.9
    var isBalanced = true

    /// `h1`
    static let headline = OBTextStyle(size: 3.25)
    /// `h1.xl`
    static let large = OBTextStyle(size: 3.7)
}

/// A headline. With `arrives`, its words rise one after another when the page
/// comes in, and it leaves with the page.
struct OBHeadline: View {
    let text: String
    var style: OBTextStyle = .headline
    /// The headline's place in the page's arrival order.
    var item: Int? = 0
    var color: Color?

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(OBLayer.self) private var layer
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var hasArrived = false
    @State private var width: CGFloat = 0

    init(_ text: String, style: OBTextStyle = .headline, item: Int? = 0, color: Color? = nil) {
        self.text = text
        self.style = style
        self.item = item
        self.color = color
    }

    private var size: CGFloat {
        let wanted = m.r(style.size)
        let available = width > 0 ? width : m.column - m.r(5.2)
        return OBWords.fittedSize(
            text, size: wanted, minimum: m.r(style.minimumSize), weight: style.weight,
            tracking: style.tracking, width: available, maxLines: style.maxLines
        )
    }

    var body: some View {
        let size = size
        let words = OBWords.split(text)
        OBWordLayout(
            lineHeight: size * style.lineHeight,
            space: OBType.width(" ", size: size, weight: style.weight, tracking: style.tracking * size),
            alignment: style.alignment,
            isBalanced: style.isBalanced
        ) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word.word)
                    .font(.ob(size, style.weight))
                    .tracking(style.tracking * size)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutValue(key: OBWordLayout.BreakBefore.self, value: word.breaks)
                    .opacity(isShown ? 1 : 0)
                    .offset(y: isShown || calm ? 0 : m.px(16))
                    .animation(arrival(of: index), value: hasArrived)
            }
        }
        .foregroundStyle(color ?? tone.text)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(OBLeave(layer: layer, isOn: item != nil))
        .onAppear { hasArrived = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.replacingOccurrences(of: "\n", with: " "))
        .accessibilityAddTraits(.isHeader)
    }

    private var isShown: Bool { item == nil || hasArrived || layer.isStill }

    private func arrival(of index: Int) -> Animation {
        let base = layer.arrivalDelay(for: item ?? 0)
        return .ob(0.52, delay: base + 0.02 + Double(index) * 0.038, calm: calm)
    }
}

/// Words that change in place: the old line lifts away, the new one rises.
struct OBSay: View {
    let text: String
    var style: OBTextStyle = .headline
    var color: Color?
    /// The box keeps this many units of height, so nothing below it jumps.
    var height: CGFloat
    var vertical: VerticalAlignment = .top

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    private var swap: AnyTransition {
        guard !calm else { return .opacity }
        return .asymmetric(
            insertion: AnyTransition.offset(y: m.px(16)).combined(with: .opacity).animation(.ob(0.55, delay: 0.11)),
            removal: AnyTransition.offset(y: m.px(-12)).combined(with: .opacity).animation(.ob(0.3))
        )
    }

    var body: some View {
        ZStack(alignment: Alignment(horizontal: style.alignment, vertical: vertical)) {
            Color.clear
            if !text.isEmpty {
                OBHeadline(text, style: style, item: nil, color: color)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(text)
                    .transition(swap)
            }
        }
        .frame(height: m.r(height))
        .animation(.ob(0.55), value: text)
    }
}

/// One line of small text that changes the same way.
struct OBSayLine: View {
    let text: String
    var size: CGFloat = 1.55
    var weight: CGFloat = 400
    var color: Color?
    var alignment: Alignment = .center

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    private var swap: AnyTransition {
        guard !calm else { return .opacity }
        return .asymmetric(
            insertion: AnyTransition.offset(y: m.px(12)).combined(with: .opacity).animation(.ob(0.45, delay: 0.09)),
            removal: AnyTransition.offset(y: m.px(-10)).combined(with: .opacity).animation(.ob(0.28))
        )
    }

    var body: some View {
        ZStack(alignment: alignment) {
            Color.clear
            if !text.isEmpty {
                Text(text)
                    .font(.ob(m.r(size), weight))
                    .foregroundStyle(color ?? tone.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .monospacedDigit()
                    .id(text)
                    .transition(swap)
            }
        }
        .frame(height: m.r(size * 1.55))
        .animation(.ob(0.45), value: text)
    }
}

/// Body text. `p` in the design: 1.65 units, 1.42 lines.
struct OBParagraph: View {
    let text: String
    var size: CGFloat = 1.65
    var item: Int? = 1
    var alignment: TextAlignment = .leading
    var color: Color?

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    init(_ text: String, size: CGFloat = 1.65, item: Int? = 1, alignment: TextAlignment = .leading, color: Color? = nil) {
        self.text = text
        self.size = size
        self.item = item
        self.alignment = alignment
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.ob(m.r(size), 400))
            .tracking(-0.006 * m.r(size))
            .lineSpacing(m.r(size) * 0.22)
            .multilineTextAlignment(alignment)
            .foregroundStyle(color ?? tone.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
            .modifier(OBOptionalItem(index: item))
    }
}

private struct OBOptionalItem: ViewModifier {
    let index: Int?

    func body(content: Content) -> some View {
        if let index { content.obItem(index) } else { content }
    }
}
