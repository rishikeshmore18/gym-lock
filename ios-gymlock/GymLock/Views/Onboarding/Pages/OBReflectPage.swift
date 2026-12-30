import SwiftUI

/// Their reason, large, under a calendar that ticks itself off. Saving it
/// ticks the third week.
struct OBReflectPage: View {
    /// The reason as a headline; the words flying in are set the same way.
    static let reasonStyle = OBTextStyle(size: 3.7, maxLines: 3, minimumSize: 2.4)

    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var isPaperIn = false
    @State private var first = OBDriver(0)
    @State private var second = OBDriver(0)
    @State private var third = OBDriver(0)
    @State private var isSaved = false

    var body: some View {
        ZStack(alignment: .top) {
            paper
            OBPageBody {
                Spacer(minLength: 0)
                OBHeadline(flow.answers.reason, style: Self.reasonStyle, item: nil)
                    // The words are still flying here from the page before.
                    .opacity(flow.flyer?.target == .reason && !layer.isLeaving ? 0 : 1)
                    .obAnchor(.reason)
                OBParagraph(remark, item: 0)
                    .padding(.top, m.r(1.5))
                    .padding(.bottom, m.r(1.6))
            }
        }
        .onChange(of: flow.signal) { _, signal in
            if signal?.kind == .saveReason, !layer.isLeaving { save() }
        }
        .task { await play() }
        .task(id: isSaved) { await moveOn() }
    }

    private var remark: String {
        let name = flow.answers.name
        return flow.answers.pattern == .stop
            ? "You start strong, then stop. \(name), this is what gets you past that."
            : "\(name), that’s the reason worth remembering."
    }

    // MARK: The paper calendar

    private var paper: some View {
        let height = m.size.height * 0.56
        // On a wide screen the sheet is drawn a little smaller and fades later,
        // so the ticked weeks stay in view as they do on a phone.
        let isWide = m.size.width > height * 1.1
        let drawn = isWide ? max(height, m.size.width * 0.86) : m.size.width
        let ticks: [Double] = [first.value, second.value, third.value]
        return Canvas { context, _ in
            Self.draw(&context, width: drawn, ticks: ticks)
        }
        .frame(width: m.size.width, height: height)
        .overlay(alignment: .bottom) {
            LinearGradient(
                stops: [
                    Gradient.Stop(color: OBTone.dark.background.opacity(0), location: 0),
                    Gradient.Stop(color: OBTone.dark.background, location: 0.8),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height * (isWide ? 0.42 : 0.62) + 2)
            .offset(y: 2)
        }
        .opacity(isPaperIn ? 1 : 0)
        .offset(y: isPaperIn || calm ? 0 : -m.px(36))
        .accessibilityHidden(true)
    }

    /// Drawn in the prototype's own box: 412 points square, from 14, 10.
    private static func draw(_ context: inout GraphicsContext, width: CGFloat, ticks: [Double]) {
        let ink = OBTone.inkColor
        let scale = width / 412
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -14, y: -10)
        context.translateBy(x: 240, y: 240)
        context.rotate(by: .degrees(-9))
        context.translateBy(x: -240, y: -240)

        // The gradient is set in the sheet's own unit square, so it slants
        // with the sheet's shape.
        var sheet = context
        sheet.translateBy(x: -40, y: 112)
        sheet.scaleBy(x: 580, y: 420)
        let shade = Gradient(colors: [Color(obHex: 0x5B5A58), Color(obHex: 0xA9A7A3), Color(obHex: 0xDDDBD6)])
        sheet.fill(
            Path(CGRect(x: 0, y: 0, width: 1, height: 1)),
            with: .linearGradient(shade, startPoint: CGPoint(x: 0, y: 1), endPoint: CGPoint(x: 1, y: 0))
        )

        let grid = OBSVGPath.path("M-40 196H540M-40 330H540M150 196V520M286 196V520M422 196V520M14 196V520")
        context.stroke(grid, with: .color(ink.opacity(0.65)), lineWidth: 1.6)

        let weeks: [(String, CGFloat)] = [("Week 1", 82), ("Week 2", 218), ("Week 3", 354)]
        for (title, x) in weeks {
            let label = context.resolve(Text(title).font(.ob(25, 600)).foregroundStyle(ink))
            let size = label.measure(in: CGSize(width: 200, height: 60))
            let baseline = label.firstBaseline(in: size)
            context.draw(label, in: CGRect(x: x - size.width / 2, y: 178 - baseline, width: size.width, height: size.height))
        }

        let marks = ["M54 266l20 24 38-58", "M190 264l20 25 38-58", "M326 264l20 25 38-58"]
        let pen = StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)
        for (index, mark) in marks.enumerated() {
            // The dash is 110 long, a little more than the tick itself.
            let drawn = min(1, max(0, ticks[index] * 110 / 100.6))
            guard drawn > 0.001 else { continue }
            context.stroke(OBSVGPath.path(mark).trimmedPath(from: 0, to: drawn), with: .color(ink), style: pen)
        }

        let box = Path(roundedRect: CGRect(x: 324, y: 232, width: 62, height: 62), cornerRadius: 9, style: .circular)
        context.stroke(box, with: .color(ink), lineWidth: 3.5)
    }

    // MARK: Timeline

    private func play() async {
        first.isCalm = calm
        second.isCalm = calm
        third.isCalm = calm
        withAnimation(.ob(0.8, calm: calm)) { isPaperIn = true }
        first.spring(to: 1, 0.42, delay: 0.65)
        second.spring(to: 1, 0.42, delay: 0.98)

        guard await pause(700) else { return }
        OBFeedback.tap()
        guard await pause(330) else { return }
        OBFeedback.tap()
    }

    private func save() {
        guard !isSaved else { return }
        isSaved = true
        OBFeedback.success()
        third.spring(to: 1, 0.34)
    }

    private func moveOn() async {
        guard isSaved else { return }
        guard await pause(calm ? 120 : 430) else { return }
        flow.go(.days)
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled && !layer.isLeaving && flow.page == .reflect
    }
}
