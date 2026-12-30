import SwiftUI

/// What the missed days add up to: a year of dots, and the lost ones fall.
struct OBCostPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var count = 0
    @State private var isTakingBack = false

    private var total: Int { flow.answers.missedDays * 52 }

    var body: some View {
        OBPageBody {
            header
            OBYearDots(
                total: total,
                isTakingBack: isTakingBack,
                isStopped: layer.isLeaving,
                onCount: { number in show(number) }
            )
            .frame(maxWidth: .infinity, minHeight: m.r(18), maxHeight: .infinity)
            .padding(.horizontal, -m.r(0.4))
            .padding(.top, m.r(2.2))
            .accessibilityHidden(true)
            OBHeadline("Each one began with a small “not today.”", style: OBTextStyle(size: 3.0), item: 1)
                .padding(.top, m.r(1.8))
            Color.clear.frame(height: m.r(1.2))
        }
        .onChange(of: flow.signal) { _, signal in
            guard signal?.kind == .takeBack, !layer.isLeaving else { return }
            takeBack()
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: m.r(1.6)) {
            Text("\(count)")
                .font(.ob(m.r(9.6), 750))
                .tracking(-0.055 * m.r(9.6))
                .monospacedDigit()
                .foregroundStyle(tone.text)
                .lineLimit(1)
                .fixedSize()
                .frame(height: m.r(8.64))
            Text("gym days\nlost in a year")
                .font(.ob(m.r(1.65), 400))
                .tracking(-0.006 * m.r(1.65))
                .lineSpacing(m.r(0.1))
                .foregroundStyle(tone.secondary)
                .fixedSize()
                .padding(.bottom, m.r(0.5))
                .obItem(0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total) gym days lost in a year")
    }

    private func show(_ number: Int) {
        guard !layer.isLeaving, number != count else { return }
        // A knock about every 13 dots, not one for each.
        if !isTakingBack, number / 13 > count / 13 {
            OBFeedback.soft()
            OBSound.drop.play()
        }
        count = number
        if !isTakingBack, number == total { OBFeedback.medium() }
    }

    private func takeBack() {
        guard !isTakingBack else { return }
        isTakingBack = true
        OBFeedback.success()
        OBSound.rise.play()
        Task {
            try? await Task.sleep(for: .milliseconds(calm ? 200 : 980))
            guard flow.page == .cost, !layer.isLeaving else { return }
            flow.go(.barrier)
        }
    }
}

/// 365 dots, 21 to a row. The clock stops as soon as nothing moves.
private struct OBYearDots: View {
    let total: Int
    let isTakingBack: Bool
    let isStopped: Bool
    let onCount: (Int) -> Void

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var start = Date()
    /// Milliseconds since the page came.
    @State private var elapsed: Double = 0
    @State private var backAt: Double?
    @State private var isRunning = true
    /// For each dot, its place in the order of falling, or -1.
    @State private var ranks: [Int] = []

    private static let fallStart: Double = 560
    private static let fallLength: Double = 1900

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isRunning || isStopped)) { timeline in
            dots
                .onChange(of: timeline.date) { _, date in tick(date) }
        }
        .onAppear {
            guard ranks.isEmpty else { return }
            start = Date()
            ranks = Self.order(total)
        }
        .onChange(of: isTakingBack) { _, isOn in
            guard isOn else { return }
            backAt = Date().timeIntervalSince(start) * 1000
            isRunning = true
        }
    }

    private var dots: some View {
        let now = elapsed
        let back = backAt
        let order = ranks
        return Canvas { context, size in
            draw(&context, size: size, now: now, back: back, order: order)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, now: Double, back: Double?, order: [Int]) {
        guard order.count == 365 else { return }
        let columns = 21
        let rows = 18
        let cellWidth = size.width / CGFloat(columns)
        let cellHeight = min(size.height / CGFloat(rows), cellWidth * 1.12)
        let radius = min(cellWidth, cellHeight) * 0.27
        // When they are taken back early, every lost dot counts as fallen.
        let fallStart = back.map { min(Self.fallStart, $0 - Self.fallLength - 700) } ?? Self.fallStart

        for index in 0..<365 {
            let x = (CGFloat(index % columns) + 0.5) * cellWidth
            let y = (CGFloat(index / columns) + 0.5) * cellHeight
            let rank = order[index]
            let appear = Self.clamp((now - Self.fallStart + 520 - Double(index) * 0.7) / 260)
            var drop: CGFloat = 0
            var alpha = 0.92
            if rank >= 0 {
                let share = Double(rank) / Double(max(total, 1))
                let begins = fallStart + share * Self.fallLength
                var fall: Double = calm ? (now > begins ? 1 : 0) : Self.clamp((now - begins) / 620)
                if let back {
                    let returned = Self.clamp((now - back - share * 420) / 420)
                    let left = 1 - returned
                    fall *= left * left * left
                }
                if fall > 0 {
                    context.fill(Self.circle(x, y, radius * 0.62), with: .color(.white.opacity(0.13)))
                }
                drop = m.px(130) * CGFloat(fall * fall)
                alpha = 0.92 * (1 - fall)
            }
            if alpha > 0.01 {
                context.fill(Self.circle(x, y + drop, radius * CGFloat(appear)), with: .color(.white.opacity(alpha * appear)))
            }
        }
    }

    private func tick(_ date: Date) {
        guard !ranks.isEmpty else { return }
        let now = date.timeIntervalSince(start) * 1000
        elapsed = now
        if let back = backAt {
            let left = Self.clamp(1 - (now - back) / 800)
            onCount(Int((Double(total) * left).rounded()))
            if now - back > 900 { isRunning = false }
        } else {
            var gone = 0
            for rank in 0..<total where now > Self.fallStart + Double(rank) / Double(max(total, 1)) * Self.fallLength {
                gone += 1
            }
            onCount(gone)
            if now > Self.fallStart + Self.fallLength + 700 { isRunning = false }
        }
    }

    /// The same shuffle as the design, so the same dots fall.
    private static func order(_ total: Int) -> [Int] {
        var days = Array(0..<365)
        var seed = 11
        for index in stride(from: 364, to: 0, by: -1) {
            seed = (seed * 16807) % 2_147_483_647
            days.swapAt(index, seed % (index + 1))
        }
        var ranks = [Int](repeating: -1, count: 365)
        for (rank, day) in days.prefix(total).enumerated() { ranks[day] = rank }
        return ranks
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    private static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
}
