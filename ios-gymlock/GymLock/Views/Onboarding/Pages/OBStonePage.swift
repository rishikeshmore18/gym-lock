import StoreKit
import SwiftUI
import UIKit
import WebKit

/// The commitment: the plan is said once, stones come together around it, the
/// user's own reason is cut into them, and a held button breaks the stone.
///
/// The scene is the approved one, unchanged, in `ob_stone.html`. This view
/// gives it the answers and turns its moments into haptics and sound. The
/// button under it is the same native button as everywhere else.
struct OBStonePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.requestReview) private var requestReview
    @State private var hasEnded = false

    /// Where Apple's rating pop-up is asked for: after the stone is gone and
    /// only the reason is left. Apple decides whether it shows. Set to false
    /// to ask for no rating in the onboarding.
    private static let asksForRating = true

    var body: some View {
        OBStoneWebView()
            .frame(width: m.size.width, height: m.size.height)
            .accessibilityElement()
            .accessibilityLabel(spoken)
            .opacity(layer.isLeaving ? 0 : 1)
            .animation(.ob(0.4), value: layer.isLeaving)
            .onAppear(perform: start)
            .onDisappear { OBStoneScene.shared.stop() }
            .onChange(of: m) { _, new in OBStoneScene.shared.resize(new) }
            .onChange(of: flow.hold.progress) { _, new in OBStoneScene.shared.hold(new) }
            .onChange(of: flow.signal) { _, signal in
                guard signal?.kind == .commit, !layer.isLeaving else { return }
                Task { await commit() }
            }
            .task { await nudge() }
            .task { await neverGetStuck() }
    }

    private var spoken: String {
        let plan = OBPlanText(answers: flow.answers, system: flow.system)
        return "Your plan. \(plan.rows.joined(separator: ". ")). Why I go: \(flow.answers.reason)"
    }

    private func start() {
        let scene = OBStoneScene.shared
        scene.onEvent = { event in
            guard !layer.isLeaving else { return }
            switch event {
            case .broke:
                OBFeedback.unlock()
                OBSound.shatter.play()
            case let .landed(isBig):
                isBig ? OBFeedback.medium() : OBFeedback.soft()
                OBSound.stone.play()
            case .said:
                OBFeedback.success()
            case .touched:
                OBFeedback.soft()
            case .ready:
                flow.isStoneReady = true
            }
        }
        // Coming back, the stone is already whole.
        scene.start(
            plan: OBPlanText(answers: flow.answers, system: flow.system),
            name: flow.answers.trimmedName,
            reason: flow.answers.reason,
            metrics: m,
            isCalm: calm,
            isFinished: layer.direction < 0
        )
    }

    /// The scene takes about nine seconds. If it never says it is done, on a
    /// phone that cannot draw it, the button comes anyway.
    private func neverGetStuck() async {
        try? await Task.sleep(for: .seconds(22))
        guard !Task.isCancelled, flow.page == .stone, !flow.isStoneReady, !flow.hasCommitted else { return }
        flow.isStoneReady = true
    }

    /// The button fills a little by itself, twice, so it is clear that it has
    /// to be held.
    private func nudge() async {
        while !flow.isStoneReady {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
        }
        await flow.coach("hold", after: 1.3, every: 1.15, isWanted: { flow.page == .stone && !flow.hold.isHolding && !flow.hasCommitted }) { _ in
            OBFeedback.soft()
            flow.holdNudge = true
            if !calm { flow.hold.settle(to: 0.3, 0.55) }
            Task {
                try? await Task.sleep(for: .milliseconds(520))
                flow.holdNudge = false
                if !flow.hold.isHolding, !flow.hasCommitted { flow.hold.settle(to: 0, 0.4) }
            }
        }
    }

    private func commit() async {
        guard !hasEnded else { return }
        hasEnded = true
        OBFeedback.unlock()
        OBSound.shatter.play()
        OBStoneScene.shared.burst()

        // The words are read first. Then the rating, once. Then on.
        let asks = Self.asksForRating && !flow.answers.hasAskedForRating
        try? await Task.sleep(for: .seconds(asks ? (calm ? 1.4 : 2.3) : (calm ? 0.7 : 1.5)))
        guard flow.page == .stone else { return }
        if asks {
            flow.answers.hasAskedForRating = true
            let watch = OBPopUpWatch()
            requestReview()
            // iOS may decide to show nothing and not say so. After a moment
            // the button is there, so nobody is ever left waiting.
            let way = Task {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled, flow.page == .stone else { return }
                flow.isWaitingForRating = true
            }
            await watch.waitUntilClosed()
            way.cancel()
        }
        guard flow.page == .stone else { return }
        flow.go(.visits)
    }
}

/// Apple's rating pop-up comes in a window of its own and tells nobody when it
/// closes. This waits for that window to go, and does not wait at all when
/// iOS decides not to show one.
@MainActor
private final class OBPopUpWatch {
    private var isUp = false
    private var hasClosed = false
    private var tokens: [any NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isUp = true }
        })
        tokens.append(center.addObserver(forName: UIWindow.didBecomeHiddenNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isUp == true { self?.hasClosed = true } }
        })
    }

    func waitUntilClosed() async {
        for _ in 0..<12 where !isUp {
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Never longer than half a minute, whatever iOS does.
        for _ in 0..<200 where isUp && !hasClosed {
            try? await Task.sleep(for: .milliseconds(150))
        }
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
    }
}

/// The plan in as few words as possible, as it is said on the stone page.
@MainActor
struct OBPlanText {
    var rows: [String]

    static let names = ["Gym", "Sleep", "Apps"]
    static let labels = ["Your gym days", "Your sleep", "Your apps"]

    init(answers: OnboardingAnswers, system: OBSystem) {
        rows = [
            "\(answers.daysText) at \(OnboardingAnswers.clock(answers.gym))",
            "\(OnboardingAnswers.clock(answers.bed)) to \(OnboardingAnswers.clock(answers.wake))",
            system.appCount.map { "\($0) locked until you arrive" } ?? "Locked until you arrive",
        ]
    }
}

// MARK: - The scene

/// Owns the one web view. It is loaded two pages early, so the stone never
/// makes anyone wait.
@MainActor
final class OBStoneScene: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Event { case broke, landed(isBig: Bool), said, touched, ready }

    static let shared = OBStoneScene()

    private(set) var view: WKWebView?
    var onEvent: ((Event) -> Void)?
    private var isLoaded = false
    /// A call made before the page had loaded.
    private var waiting: String?
    private var lastHold: Double = -1
    private var lastStart: [String: Any] = [:]

    func warm() {
        guard view == nil else { return }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(OBWeakHandler(self), name: "gymlock")
        configuration.suppressesIncrementalRendering = true
        let web = WKWebView(frame: UIScreen.main.bounds, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.pinchGestureRecognizer?.isEnabled = false
        web.allowsLinkPreview = false
        web.navigationDelegate = self
        view = web
        isLoaded = false
        guard let url = Bundle.main.url(forResource: "ob_stone", withExtension: "html") else {
            assertionFailure("ob_stone.html is missing from the app")
            return
        }
        web.loadFileURL(url, allowingReadAccessTo: url)
    }

    func start(plan: OBPlanText, name: String, reason: String, metrics m: OBMetrics, isCalm: Bool, isFinished: Bool) {
        warm()
        lastHold = -1
        let config: [String: Any] = [
            "unit": m.unit, "top": m.safeTop, "bottom": m.safeBottom,
            "calm": isCalm, "finished": isFinished,
            "reason": reason, "names": OBPlanText.names, "labels": OBPlanText.labels, "rows": plan.rows,
            "building": "Building your plan.", "andReason": "And your reason.",
            "ready": name.isEmpty ? "Your plan is ready." : "\(name), your plan is ready.",
            "stays": "Your reason stays.",
        ]
        lastStart = config
        run("OBStone.start(\(Self.json(config)))")
    }

    func resize(_ m: OBMetrics) {
        run("OBStone.layout(\(Self.json(["unit": m.unit, "top": m.safeTop, "bottom": m.safeBottom])))")
    }

    func hold(_ progress: Double) {
        guard isLoaded, abs(progress - lastHold) > 0.004 else { return }
        lastHold = progress
        run("OBStone.hold(\(progress))")
    }

    func burst() { run("OBStone.burst()") }

    /// Stops drawing, but keeps the loaded page for a visit back.
    func stop() {
        onEvent = nil
        run("OBStone.stop()")
    }

    /// The onboarding is over: give the memory back.
    func release() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "gymlock")
        view?.removeFromSuperview()
        view = nil
        waiting = nil
    }

    private func run(_ script: String) {
        guard isLoaded, let view else {
            waiting = script
            return
        }
        // Nothing to return: `void` keeps the promise of an async function
        // from being sent back as an error.
        view.evaluateJavaScript("void \(script)", completionHandler: nil)
    }

    private static func json(_ value: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "break": onEvent?(.broke)
        case "land": onEvent?(.landed(isBig: body["big"] as? Bool ?? false))
        case "said": onEvent?(.said)
        case "touch": onEvent?(.touched)
        case "ready": onEvent?(.ready)
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        guard let script = waiting else { return }
        waiting = nil
        run(script)
    }

    /// iOS can take the page's memory away in the background. It is loaded
    /// again, and the scene starts from its finished state.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        if onEvent != nil, !lastStart.isEmpty {
            lastStart["finished"] = true
            waiting = "OBStone.start(\(Self.json(lastStart)))"
        }
        webView.reload()
    }
}

@MainActor
private final class OBWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// A plain box the shared web view is put into, so leaving the page never
/// throws the loaded scene away. The web view keeps its full size until the box
/// has one: a page that is squeezed to nothing measures itself as nothing.
private final class OBStoneBox: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        for view in subviews where view.frame != bounds { view.frame = bounds }
    }
}

private struct OBStoneWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> OBStoneBox {
        let box = OBStoneBox()
        box.backgroundColor = .clear
        OBStoneScene.shared.warm()
        if let web = OBStoneScene.shared.view { box.addSubview(web) }
        return box
    }

    func updateUIView(_ uiView: OBStoneBox, context: Context) {}
}
