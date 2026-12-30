import SwiftUI

/// Home without a plan: it can be seen, and every touch on it opens the price
/// page.
///
/// The page also opens by itself in two cases: once when a plan ends, because
/// the alarms stop with it, and when someone has paid but iPhone was never
/// asked for what the app needs.
struct MembershipGate: ViewModifier {
    @Environment(GymSessionCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShown = false
    @State private var isWanted = false
    /// A new Home when the plan ends: whatever was open over the old one
    /// closes with it.
    @State private var home = 0

    private var shop: MembershipStore { .shared }
    private var needsSetup: Bool { shop.isEntitled && shop.needsSetup }
    private var isFree: Bool {
        scenePhase == .active && !coordinator.isSessionLive && !LaunchCover.shared.isHoldingApp
    }

    func body(content: Content) -> some View {
        content
            .id(home)
            .accessibilityHidden(shop.isLocked)
            .overlay { if shop.isLocked { touch } }
            .fullScreenCover(isPresented: $isShown) {
                MembershipPage { isShown = false }
            }
            .onChange(of: shop.isLocked) { _, isLocked in
                guard isLocked, !isShown else { return }
                home += 1
                isWanted = true
            }
            .onChange(of: needsSetup, initial: true) { _, needs in
                if needs, !isShown { isWanted = true }
            }
            .task(id: isWanted && isFree) {
                guard isWanted, isFree else { return }
                // Lets the launch, or a page that was open, get out of the way.
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled else { return }
                isWanted = false
                isShown = shop.isLocked || needsSetup
            }
    }

    /// Takes every touch: a tap, a scroll, the tab bar.
    private var touch: some View {
        Color.clear
            .contentShape(.rect)
            .ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 0).onEnded { _ in open() })
            .accessibilityElement()
            .accessibilityLabel("Subscribe to use GymLock")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
    }

    private func open() {
        guard !isShown, isFree else { return }
        Haptics.press()
        isWanted = false
        isShown = true
    }
}

/// The onboarding's own price page, and its setup page where that was never
/// done, over Home.
private struct MembershipPage: View {
    let close: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(GymSessionCoordinator.self) private var coordinator
    @State private var flow: OBFlow?

    var body: some View {
        ZStack {
            OBTone.dark.background.ignoresSafeArea()
            if let flow { OBStage(flow: flow) }
        }
        .preferredColorScheme(OBAppearance.shared.isDark ? .dark : .light)
        .onAppear {
            guard flow == nil else { return }
            OrientationDelegate.isPortraitOnly = true
            let shop = MembershipStore.shared
            let new = OBFlow(
                overHome: shop.isEntitled ? .setup : .price,
                system: OBSystem(store: store, coordinator: coordinator),
                shop: shop
            )
            new.onFinish = {
                shop.needsSetup = false
                coordinator.setMembership(isOpen: shop.isOpen)
                close()
            }
            new.onLeave = close
            flow = new
        }
        .onDisappear {
            OrientationDelegate.isPortraitOnly = false
            OBFeedback.shutdown()
        }
    }
}
