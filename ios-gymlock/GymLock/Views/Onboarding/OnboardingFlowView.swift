import Combine
import FamilyControls
import Observation
import SwiftUI
import UIKit

/// The onboarding, from the first chain to Home.
///
/// One stage, one dial, one button. Pages come and go on the stage; the dial
/// and the button stay and change with them, so the whole thing reads as one
/// continuous scene instead of a stack of screens.
struct OnboardingFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(GymSessionCoordinator.self) private var coordinator
    @State private var flow: OBFlow?

    var body: some View {
        ZStack {
            OBTone.dark.background.ignoresSafeArea()
            if let flow {
                OBStage(flow: flow).offset(y: -48)
            }
        }
        .onAppear {
            guard flow == nil else { return }
            #if DEBUG
            OBDebug.seedIfAsked(store: store)
            #endif
            let new = OBFlow(
                system: OBSystem(store: store, coordinator: coordinator),
                shop: .shared
            )
            new.onFinish = {
                OnboardingFinisher.apply(new.answers, to: store)
                MembershipStore.shared.needsSetup = false
                coordinator.setMembership(isOpen: MembershipStore.shared.isOpen)
                store.stage = .home
                // From here on the real bedtime counts, so the locks and the
                // alarms start on it.
                coordinator.beginPlan()
                coordinator.armArrivalIfPossible()
                coordinator.reconcileWindDown()
                store.refreshStreak()
                Task { await coordinator.syncAlarms() }
                OBFeedback.shutdown()
                OBStoneScene.shared.release()
            }
            new.onLeave = {
                // Their plan is kept and shown, but nothing rings or locks,
                // and iPhone is asked for nothing until they subscribe.
                OnboardingFinisher.apply(new.answers, to: store)
                MembershipStore.shared.needsSetup = true
                coordinator.setMembership(isOpen: false)
                store.stage = .home
                coordinator.pausePlan()
                store.refreshStreak()
                OBFeedback.shutdown()
                OBStoneScene.shared.release()
            }
            flow = new
        }
    }
}

/// The colour of the status bar follows the page. Read by `ContentView`, which
/// keeps the rest of the app in light mode.
@Observable
@MainActor
final class OBAppearance {
    static let shared = OBAppearance()
    var isDark = true
}

// MARK: - The stage

struct OBStage: View {
    @Bindable var flow: OBFlow

    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.scenePhase) private var scenePhase
    /// Nil until the screen has been measured, for one frame.
    @State private var metrics: OBMetrics?
    /// What it takes to put the scene's corner in the screen's corner. Zero
    /// wherever the layout already did.
    @State private var shift = CGSize.zero

    var body: some View {
        ZStack {
            ruler
            if let metrics {
                // The scene is exactly as large as the screen, and it is laid
                // on a sheet that covers the screen. On one phone it still sat
                // 48 points too high, so the scene also asks UIKit where it
                // really is and moves itself into the corner.
                Color.clear
                    .overlay(alignment: .topLeading) {
                        scene(metrics)
                            .background { OBCornerProbe(shift: shift) { shift = $0 } }
                            .offset(shift)
                    }
                    .ignoresSafeArea()
                    .environment(\.ob, metrics)
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(flow)
        .dynamicTypeSize(.large)
        .modifier(OBKeyboardWatch(flow: flow))
        .modifier(OBSheets(flow: flow))
        .onAppear {
            flow.isCalm = calm
            OBAppearance.shared.isDark = flow.page.tone.isDark
            OBFeedback.prepare()
            flow.dial.loadLogo(isNeededNow: flow.page == .price)
            Task { await flow.shop.load() }
            flow.begin()
        }
        .onChange(of: calm) { _, new in flow.isCalm = new }
        .onChange(of: flow.page) { _, page in OBAppearance.shared.isDark = page.tone.isDark }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings: a permission may have changed there.
            guard phase == .active else { return }
            Task { await flow.system.refresh() }
        }
    }

    /// Measures the screen, the notch and the home bar. Draws nothing.
    private var ruler: some View {
        Color.clear
            .onGeometryChange(for: OBMetrics.self) { proxy in
                let insets = proxy.safeAreaInsets
                return OBMetrics(
                    size: CGSize(
                        width: proxy.size.width + insets.leading + insets.trailing,
                        height: proxy.size.height + insets.top + insets.bottom
                    ),
                    safeTop: insets.top,
                    safeBottom: insets.bottom
                )
            } action: { new in
                guard new.size.width > 1, new.size.height > 1 else { return }
                metrics = new
                flow.metrics = new
            }
            .ignoresSafeArea(.keyboard)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private func scene(_ m: OBMetrics) -> some View {
        ZStack(alignment: .topLeading) {
            flow.page.tone.background
            ForEach(flow.layers) { layer in
                OBLayerView(layer: layer)
            }
            OBDialView(dial: flow.dial, footHeight: flow.footHeight)
            OBFlyerView()
            OBClockHint()
            OBFingerView(finger: flow.finger)
            OBFooter()
            OBChrome()
            OBToast()
        }
        .frame(width: m.size.width, height: m.size.height)
        .clipped()
        .coordinateSpace(.named(OBStageSpace.name))
        .environment(\.obTone, flow.page.tone)
    }
}

/// Measures how far the scene is from the corner of the screen it is drawn on,
/// with UIKit's own numbers, and reports the shift that puts it there.
private struct OBCornerProbe: UIViewRepresentable {
    /// The shift in use now. Each change of it is measured again.
    let shift: CGSize
    let correct: (CGSize) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.shift = shift
        probe.correct = correct
        probe.measureSoon()
    }

    final class Probe: UIView {
        var shift = CGSize.zero
        var correct: ((CGSize) -> Void)?
        private var isWaiting = false
        private var measuredSize = CGSize.zero
        /// Corrections left at this size, so two layouts can never argue.
        private var tries = 3

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measureSoon()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            measureSoon()
        }

        /// After this layout is done, when the position is final.
        func measureSoon() {
            guard !isWaiting else { return }
            isWaiting = true
            DispatchQueue.main.async { [weak self] in
                self?.isWaiting = false
                self?.measure()
            }
        }

        private func measure() {
            guard window != nil, let screen = screenView, bounds.height > 1 else { return }
            if measuredSize != bounds.size {
                measuredSize = bounds.size
                tries = 3
            }
            let corner = convert(CGPoint.zero, to: screen)
            guard abs(corner.x) > 0.5 || abs(corner.y) > 0.5, tries > 0 else { return }
            // Further away than any notch is not a layout that went wrong.
            guard abs(corner.x) < 200, abs(corner.y) < 200 else { return }
            tries -= 1
            correct?(CGSize(width: shift.width - corner.x, height: shift.height - corner.y))
        }

        /// The full-screen view this scene lives in. Not the window: a page
        /// that is still sliding in is somewhere else in the window.
        private var screenView: UIView? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller.view }
                responder = current.next
            }
            return window
        }
    }
}

// MARK: - One page

private struct OBLayerView: View {
    let layer: OBLayer

    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        OBPageContent(page: layer.page)
            .frame(width: m.size.width, height: m.size.height)
            .background {
                // Only a page that opens over another colour brings its own
                // ground. Two pages of one colour share the stage's.
                if hasGround { layer.page.tone.background }
            }
            .clipShape(OBOpening(
                progress: layer.opening,
                button: flow.anchors[.button] ?? CGRect(x: m.size.width * 0.05, y: m.size.height - 90, width: m.size.width * 0.9, height: 56),
                corner: m.r(1.6),
                circle: layer.page.opensFromDial
                    ? CGPoint(x: flow.dial[.x], y: min(flow.dial[.y], Double(m.size.height) * 1.05))
                    : nil
            ))
            .opacity(layer.isLeaving && !hasGround && !layer.isHole ? 0 : 1)
            .animation(.ob(0.42), value: layer.isLeaving)
            .allowsHitTesting(!layer.isLeaving)
            .accessibilityHidden(layer.isLeaving)
            .environment(layer)
            .environment(\.obTone, layer.page.tone)
    }

    private var hasGround: Bool {
        layer.isLeaving ? layer.isCovered : !layer.isSameTone
    }
}

/// A page opening out of the button, or out of the dial.
nonisolated private struct OBOpening: Shape {
    var progress: CGFloat
    var button: CGRect
    var corner: CGFloat
    var circle: CGPoint?

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard progress < 0.9995 else { return Path(rect) }
        let p = max(0, progress)
        if let circle {
            let radius = p * hypot(rect.width, rect.height) * 1.15
            return Path(ellipseIn: CGRect(x: circle.x - radius, y: circle.y - radius, width: radius * 2, height: radius * 2))
        }
        let q = 1 - p
        let opened = CGRect(
            x: button.minX * q,
            y: button.minY * q,
            width: rect.width - button.minX * q - (rect.width - button.maxX) * q,
            height: rect.height - button.minY * q - (rect.height - button.maxY) * q
        )
        let radius = max(0, corner + min(1, p * 4) * corner * 1.5 * q)
        return Path(roundedRect: opened, cornerRadius: min(radius, opened.height / 2), style: .continuous)
    }
}

/// Which view draws which page.
private struct OBPageContent: View {
    let page: OBPage

    var body: some View {
        switch page {
        case .chains: OBChainsPage()
        case .wall: OBWallPage()
        case .open: OBOpeningPage()
        case .solve: OBSolvePage()
        case .name: OBNamePage()
        case .life, .pattern, .barrier, .why: OBQuestionPage(page: page)
        case .miss: OBMissedPage()
        case .cost: OBCostPage()
        case .deeper: OBDeeperPage()
        case .reflect: OBReflectPage()
        case .days: OBDaysPage()
        case .bed, .wake, .train: OBClockPage(page: page)
        case .sched: OBSchedulePage()
        case .apps: OBAppsPage()
        case .demo: OBDemoPage()
        case .video: OBVideoPage()
        case .record: OBRecordPage()
        case .stone: OBStonePage()
        case .visits: OBVisitsPage()
        case .day: OBDayPage()
        case .price: OBPricePage()
        case .offer: OBOfferPage()
        case .setup: OBSetupPage()
        case .done: OBDonePage()
        }
    }
}

// MARK: - The button

private struct OBFooter: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm
    /// Kept while the button slides away, so it does not empty first.
    @State private var last: OBFoot?
    @State private var isPressed = false
    /// Goes back to false even when iOS takes the touch away, so a call or an
    /// alert can never finish a promise nobody is holding.
    @GestureState private var isTouching = false

    var body: some View {
        let foot = flow.foot
        let shown = foot ?? last
        VStack(spacing: 0) {
            if let shown {
                if !shown.note.isEmpty {
                    Text(shown.note)
                        .font(.ob(m.r(1.25), 400))
                        .lineSpacing(m.r(0.25))
                        .multilineTextAlignment(.center)
                        .opacity(0.66)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, m.r(0.6))
                        .padding(.bottom, m.r(1))
                }
                button(shown, isLive: foot != nil)
                if !shown.secondary.isEmpty { links(shown.secondary) }
            }
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, m.r(1.9))
        .padding(.top, m.r(1.2))
        .padding(.bottom, m.safeBottom + m.r(1.6))
        .frame(width: m.column)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            measured = height
            report(foot != nil)
        }
        .offset(y: foot == nil ? m.r(5) : -lift)
        .opacity(foot == nil ? 0 : 1)
        .animation(.ob(foot == nil ? 0.32 : 0.45, delay: foot == nil ? 0 : 0.1), value: foot == nil)
        .allowsHitTesting(foot != nil)
        .accessibilityHidden(foot == nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onChange(of: foot?.title, initial: true) { if let foot = flow.foot { last = foot } }
        .onChange(of: foot?.note) { if let foot = flow.foot { last = foot } }
        .onChange(of: foot?.secondary.map(\.title)) { if let foot = flow.foot { last = foot } }
        .onChange(of: foot == nil) { _, isGone in report(!isGone) }
    }

    @State private var measured: CGFloat = 0

    /// Only the button rises with the keyboard. The page stays where it is.
    private var lift: CGFloat { max(0, flow.keyboardHeight - m.safeBottom - m.r(0.4)) }

    private func report(_ isShown: Bool) {
        let height = isShown ? measured : m.safeBottom + m.r(2)
        if abs(flow.footHeight - height) > 0.5 { flow.footHeight = height }
    }

    private func button(_ foot: OBFoot, isLive: Bool) -> some View {
        let gated = flow.isGated
        let enabled = foot.isEnabled && !gated && !foot.isBusy
        return ZStack {
            RoundedRectangle(cornerRadius: m.r(1.6), style: .continuous)
                .fill(gated ? waiting : tone.on)
            if gated {
                OBGateFill(duration: flow.gateDuration, color: tone.isDark ? .white.opacity(0.13) : .black.opacity(0.075))
                    .id(flow.page)
            }
            if foot.isHold {
                Color(white: 0.35)
                    .scaleEffect(x: flow.hold.progress, anchor: .leading)
            }
            if foot.isBusy {
                ProgressView().tint(tone.onText)
            } else {
                Text(foot.title)
                    .font(.ob(m.r(1.75), 650))
                    .tracking(-0.012 * m.r(1.75))
                    .foregroundStyle(gated ? waitingText : foot.isHold && flow.hold.progress > 0.5 ? .white : tone.onText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, m.r(1.4))
                    .id(foot.title)
                    .transition(titleSwap)
            }
        }
        .animation(.ob(0.34), value: foot.title)
        .animation(.easeOut(duration: 0.3), value: gated)
        .frame(height: max(m.r(5.7), 48))
        .clipShape(.rect(cornerRadius: m.r(1.6), style: .continuous))
        .opacity(foot.isEnabled || gated ? 1 : 0.32)
        .animation(.easeOut(duration: 0.2), value: foot.isEnabled)
        .scaleEffect(isPressed ? 0.97 : flow.holdNudge ? 0.965 : 1)
        .animation(isPressed ? .ob(0.16) : .ob(0.32, 0.65), value: isPressed)
        .animation(.ob(0.3, 0.7), value: flow.holdNudge)
        .contentShape(.rect)
        .gesture(press(foot, isEnabled: enabled && isLive))
        .onChange(of: isTouching) { _, isDown in
            guard !isDown, isPressed else { return }
            isPressed = false
            flow.hold.release()
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { flow.place(.button, $0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(foot.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(foot.isHold ? "Double tap to commit" : "")
        .accessibilityAction { if enabled, isLive { fire(foot) } }
        .accessibilityRespondsToUserInteraction(enabled)
    }

    private var titleSwap: AnyTransition {
        guard !calm else { return AnyTransition.opacity }
        return .asymmetric(
            insertion: AnyTransition.offset(y: m.px(8)).combined(with: .opacity),
            removal: .identity
        )
    }

    private var waiting: Color { tone.isDark ? .white.opacity(0.1) : Color(red: 227 / 255, green: 225 / 255, blue: 219 / 255) }
    private var waitingText: Color { tone.isDark ? .white.opacity(0.46) : Color(red: 122 / 255, green: 120 / 255, blue: 115 / 255) }

    /// Answers to the touch, not to the release, and can still be called off
    /// by sliding away.
    private func press(_ foot: OBFoot, isEnabled: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                guard isEnabled else { return }
                let isInside = isNear(value.location)
                guard isInside != isPressed else { return }
                isPressed = isInside
                if foot.isHold {
                    if isInside { flow.hold.press(foot.action) } else { flow.hold.release() }
                }
            }
            .onEnded { value in
                let wasPressed = isPressed
                isPressed = false
                if foot.isHold {
                    flow.hold.release()
                } else if wasPressed, isEnabled, isNear(value.location) {
                    fire(foot)
                }
            }
    }

    private func isNear(_ point: CGPoint) -> Bool {
        let width = m.column - m.r(3.8)
        return CGRect(x: 0, y: 0, width: width, height: max(m.r(5.7), 48)).insetBy(dx: -24, dy: -32).contains(point)
    }

    private func fire(_ foot: OBFoot) {
        OBFeedback.tap()
        foot.action()
    }

    private func links(_ links: [OBFoot.Link]) -> some View {
        HStack(spacing: m.r(0.2)) {
            ForEach(links) { link in
                Button {
                    OBFeedback.tap()
                    link.action()
                } label: {
                    Text(link.title)
                        .font(.ob(m.r(1.45), 550))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .opacity(0.72)
                        .padding(.horizontal, m.r(1))
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(OBPressStyle())
            }
        }
        .padding(.top, m.r(0.5))
    }
}

/// The button filling while the page plays.
private struct OBGateFill: View {
    let duration: Double
    let color: Color
    @State private var isFull = false

    var body: some View {
        color
            .scaleEffect(x: isFull ? 1 : 0, anchor: .leading)
            .animation(.linear(duration: duration), value: isFull)
            .onAppear { isFull = true }
    }
}

// MARK: - Back and skip

private struct OBChrome: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    var body: some View {
        let side = m.touch(4.4)
        HStack {
            Button(action: flow.goBack) {
                OBIconView(icon: .back, size: m.r(2))
                    .frame(width: side, height: side)
                    .contentShape(.circle)
            }
            .buttonStyle(OBPressStyle(scale: 0.92))
            .obGlass(in: .circle)
            .accessibilityLabel("Back")
            .modifier(OBShown(isShown: flow.back != nil))
            Spacer()
            Button(action: flow.skip) {
                Text("Skip")
                    .font(.ob(m.r(1.5), 600))
                    .padding(.horizontal, m.r(1.7))
                    .frame(height: side)
                    .contentShape(.capsule)
            }
            .buttonStyle(OBPressStyle(scale: 0.94))
            .obGlass(in: .capsule)
            .modifier(OBShown(isShown: flow.canSkip))
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, m.r(1.8))
        .frame(width: m.column)
        .frame(maxWidth: .infinity)
        .padding(.top, m.safeTop + m.r(1.4))
    }
}

private struct OBShown: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .scaleEffect(isShown ? 1 : 0.8)
            .animation(.ob(0.3), value: isShown)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

extension View {
    /// Apple's Liquid Glass on iOS 26, a plain blur before it. Floating
    /// controls only.
    @ViewBuilder
    func obGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(Color.gray.opacity(0.22), lineWidth: 1) }
        }
    }
}

// MARK: - Small things on top

private struct OBToast: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            if let toast = flow.toast {
                Text(toast)
                    .font(.ob(m.r(1.5), 600))
                    .foregroundStyle(flow.page.tone.isDark ? OBTone.inkColor : .white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, m.r(2))
                    .padding(.vertical, m.r(1.3))
                    .background(flow.page.tone.on, in: .rect(cornerRadius: m.r(2.2), style: .continuous))
                    .padding(.horizontal, m.r(6.8))
                    .padding(.top, m.safeTop + m.r(1.2))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: toast) }
            }
        }
        .allowsHitTesting(false)
    }
}

/// "Spin the clock", over the dial.
private struct OBClockHint: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m

    private static let arrows = OBIcon([.path("M4 12h16M8 8l-4 4 4 4M16 8l4 4-4 4")])

    var body: some View {
        HStack(spacing: m.r(0.8)) {
            OBIconView(icon: Self.arrows, size: m.r(2))
            Text("Spin the clock").font(.ob(m.r(1.5), 550))
        }
        .foregroundStyle(.white)
        .opacity(flow.isClockHintShown ? 1 : 0)
        .animation(.ob(0.35), value: flow.isClockHintShown)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, flow.footHeight + m.r(0.6))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct OBFingerView: View {
    let finger: OBFinger?
    @Environment(\.ob) private var m
    @State private var shown: OBFinger?

    var body: some View {
        let isUp = finger != nil
        ZStack {
            if let place = finger ?? shown {
                Circle()
                    .fill(place.isOnLight ? Color.black.opacity(0.26) : .white.opacity(0.42))
                    .overlay { Circle().stroke(.white, lineWidth: m.r(0.2)) }
                    .shadow(color: .black.opacity(0.35), radius: m.r(0.7), y: m.r(0.4))
                    .frame(width: m.r(4.4), height: m.r(4.4))
                    .scaleEffect(!isUp ? 1.4 : place.isPressed ? 0.86 : 1)
                    .opacity(isUp ? 1 : 0)
                    .animation(.ob(0.3), value: isUp)
                    .animation(.ob(0.2), value: place.isPressed)
                    .position(place.point)
            }
        }
        .onChange(of: finger) { old, new in shown = new ?? old }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The user's own words, travelling to where the next page needs them.
private struct OBFlyerView: View {
    @Environment(OBFlow.self) private var flow

    var body: some View {
        if let flyer = flow.flyer, let goal = flow.anchors[flyer.target] {
            OBFlyingText(flyer: flyer, goal: goal).id(flyer.id)
        }
    }
}

private struct OBFlyingText: View {
    let flyer: OBFlyer
    let goal: CGRect

    @Environment(OBFlow.self) private var flow
    @State private var hasLanded = false

    var body: some View {
        content
            .scaleEffect(hasLanded ? 1 : flyer.fromSize / max(flyer.toSize, 1), anchor: .topLeading)
            .offset(x: hasLanded ? goal.minX : flyer.from.minX, y: hasLanded ? goal.minY : flyer.from.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.ob(0.5)) { hasLanded = true } completion: {
                    if flow.flyer?.id == flyer.id { flow.flyer = nil }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let style = flyer.style {
            OBHeadline(flyer.text, style: style, item: nil, color: .white.opacity(flyer.opacity))
                .frame(width: goal.width)
                .fixedSize(horizontal: false, vertical: true)
                .environment(OBLayer(page: flow.page, direction: 1, isSameTone: true, isStill: true))
        } else {
            Text(flyer.text)
                .font(.ob(flyer.toSize, flyer.weight))
                .foregroundStyle(.white.opacity(flyer.opacity))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: goal.width, height: goal.height, alignment: .leading)
        }
    }
}

// MARK: - Keyboard

/// The page does not move for the keyboard. Only the button does.
private struct OBKeyboardWatch: ViewModifier {
    let flow: OBFlow

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let covered = max(0, flow.metrics.size.height - end.minY)
                withAnimation(.ob(0.36)) { flow.keyboardHeight = end.minY <= 0 ? 0 : covered }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.ob(0.36)) { flow.keyboardHeight = 0 }
            }
    }
}

// MARK: - Sheets

/// Apple's app picker, and the gym search.
private struct OBSheets: ViewModifier {
    @Bindable var flow: OBFlow

    func body(content: Content) -> some View {
        @Bindable var system = flow.system
        return content
            .familyActivityPicker(
                isPresented: Binding(
                    get: { system.isPickingApps && !system.isDemoShield },
                    set: { system.isPickingApps = $0 }
                ),
                selection: $system.selection
            )
            .sheet(isPresented: Binding(
                get: { system.isPickingApps && system.isDemoShield },
                set: { system.isPickingApps = $0 }
            )) {
                OBStandInPicker(system: system)
                    .environment(\.ob, flow.metrics)
            }
            .sheet(isPresented: $flow.isSheetOpen) {
                OBGymSheet()
                    .environment(flow)
                    .environment(\.ob, flow.metrics)
            }
            .onChange(of: system.isPickingApps) { _, isOpen in
                guard !isOpen else { return }
                system.saveApps()
                if system.hasApps { OBFeedback.success() }
            }
    }
}
