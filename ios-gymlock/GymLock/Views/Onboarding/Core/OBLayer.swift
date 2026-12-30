import Observation
import SwiftUI

/// One page on the stage: which it is, how it came in, and whether it is on
/// its way out. Its content reads this to arrive and leave together.
@Observable
@MainActor
final class OBLayer: Identifiable {
    let id = UUID()
    let page: OBPage
    /// 1 going forward, -1 going back.
    let direction: CGFloat
    /// The page before had the same colour, so the two cross over in place.
    let isSameTone: Bool
    /// No arrival at all: the first page after a restart, or a preview.
    let isStill: Bool
    /// Extra wait before the content comes in (the clock has to grow first).
    let late: Double

    /// Set when the next page takes over.
    private(set) var isLeaving = false
    private(set) var leavingDirection: CGFloat = 1
    /// The wall leaves by opening up, not by fading.
    private(set) var isHole = false
    /// The next page opens over this one, so nothing here has to move.
    private(set) var isCovered = false
    /// The button's height at the moment this page left, so a page on its way
    /// out does not shift when the next one has a taller footer.
    private(set) var frozenFoot: CGFloat?
    /// How far a page of the other colour has opened, 0 to 1.
    var opening: CGFloat = 1

    init(page: OBPage, direction: CGFloat, isSameTone: Bool, isStill: Bool = false, late: Double = 0) {
        self.page = page
        self.direction = direction
        self.isSameTone = isSameTone
        self.isStill = isStill
        self.late = late
    }

    func leave(_ direction: CGFloat, foot: CGFloat, isHole: Bool = false, isCovered: Bool = false) {
        self.isHole = isHole
        self.isCovered = isCovered
        frozenFoot = foot
        leavingDirection = direction
        isLeaving = true
    }

    /// When the element at `index` starts to arrive, in seconds.
    func arrivalDelay(for index: Int) -> Double {
        late + (isSameTone ? 0.07 : 0.19) + Double(min(index, 6)) * 0.045
    }
}

extension EnvironmentValues {
    @Entry var obTone: OBTone = .dark
}

// MARK: - Arriving and leaving

/// The page's elements rise in, one after another, and lift away together.
struct OBItem: ViewModifier {
    let index: Int

    @Environment(\.ob) private var m
    @Environment(OBLayer.self) private var layer
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        let shown = hasArrived || layer.isStill
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || calm ? 0 : m.px(layer.isSameTone ? 30 : 22) * layer.direction)
            .animation(.ob(0.5, delay: layer.arrivalDelay(for: index), calm: calm), value: hasArrived)
            .modifier(OBLeave(layer: layer))
            .onAppear { hasArrived = true }
    }
}

struct OBLeave: ViewModifier {
    let layer: OBLayer
    var isOn = true

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    func body(content: Content) -> some View {
        let gone = isOn && layer.isLeaving && !layer.isCovered
        content
            .opacity(gone ? 0 : 1)
            .offset(y: gone && !calm ? m.px(-26) * layer.leavingDirection : 0)
            .animation(.ob(0.26), value: gone)
    }
}

extension View {
    /// Marks an element of a page. `index` is its place in the arrival order.
    func obItem(_ index: Int) -> some View { modifier(OBItem(index: index)) }
}

/// Tells the flow where a part of the page is, in stage points. Attach it
/// outside `obItem`, so the arrival motion is not reported as a new place.
private struct OBAnchor: ViewModifier {
    let key: OBAnchorKey

    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
            guard !layer.isLeaving, frame.width > 0 else { return }
            flow.place(key, frame)
        }
    }
}

nonisolated enum OBStageSpace { static let name = "onboarding.stage" }

extension View {
    func obAnchor(_ key: OBAnchorKey) -> some View { modifier(OBAnchor(key: key)) }
}

// MARK: - The page's column

/// The column a page's content sits in: the design's top edge, its side
/// margins, and the space the button needs at the bottom.
struct OBPageBody<Content: View>: View {
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var content: Content

    @Environment(\.ob) private var m
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer

    var body: some View {
        VStack(alignment: alignment, spacing: 0) { content }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
            .padding(.horizontal, m.r(2.6))
            .padding(.top, m.safeTop + m.r(layer.page.top))
            .padding(.bottom, max(layer.frozenFoot ?? flow.footHeight, m.safeBottom + m.r(2)))
            .frame(width: m.column)
            .frame(maxWidth: .infinity)
    }
}

/// The quiet line above a question: the user's last answer.
struct OBEcho: View {
    let text: String

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer

    var body: some View {
        Text(text)
            .font(.ob(m.r(1.6), 400))
            .foregroundStyle(tone.tertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: m.r(2.2), maxHeight: m.r(2.2), alignment: .leading)
            // The text itself is still flying here from the page before.
            .opacity(flow.flyer?.target == .echo && !layer.isLeaving ? 0 : 1)
            .obAnchor(.echo)
            .modifier(OBLeave(layer: layer))
            .modifier(OBEchoArrival())
            .padding(.bottom, m.r(1))
    }
}

/// Without a flying answer the line simply fades in with the page.
private struct OBEchoArrival: ViewModifier {
    @Environment(OBLayer.self) private var layer
    @Environment(OBFlow.self) private var flow
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        content
            .opacity(hasArrived || layer.isStill || flow.flyer != nil ? 1 : 0)
            .animation(.ob(0.4, delay: layer.arrivalDelay(for: 0)), value: hasArrived)
            .onAppear { hasArrived = true }
    }
}
