import StoreKit
import SwiftUI

/// The annual plan. Every figure is the App Store's own.
struct OBPricePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    var body: some View {
        OBPageBody {
            slot
            OBHeadline("Build the habit you came here for.", style: OBTextStyle(size: 3.0), item: 0)
                .padding(.top, m.r(1.4))
            checks
                .padding(.top, m.r(1.5))
            Spacer(minLength: 0)
            price
                .frame(maxWidth: .infinity)
                .padding(.top, m.r(0.8))
                .padding(.bottom, m.r(0.2))
                .obItem(5)
        }
        .onAppear { arrive() }
        .modifier(OBPaidUnlock(showsLogo: true))
    }

    /// The logo sits here and can be turned with a finger.
    private var slot: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: m.r(16.4))
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(OBStageSpace.name))
                    .onChanged { value in
                        guard !layer.isLeaving else { return }
                        flow.dial.turnLogo(by: value.translation.width)
                    }
                    .onEnded { value in flow.dial.releaseLogo(velocity: value.velocity.width) }
            )
            .accessibilityHidden(true)
            .obAnchor(.emblemSlot)
    }

    private func arrive() {
        flow.dial.spring([.visitCount: 66], 0.8)
        flow.dial.spring([.unlock: 0], 0.4)
        flow.dial.spring([.yaw: 0], 1.3, 0.35, velocity: [.yaw: 4.5])
    }

    private var checks: some View {
        VStack(spacing: 0) {
            check("An alarm for every gym day", item: 1)
            check(flow.system.waitingText, item: 2)
            check("Protected nights, so you wake up ready", item: 3)
            check("Streaks that survive a bad week", item: 4, isLast: true)
        }
    }

    private func check(_ text: String, item: Int, isLast: Bool = false) -> some View {
        OBRow(icon: .tick, padding: 0.9, minHeight: 0, isLast: isLast) {
            Text(text)
                .font(.ob(m.r(1.55), 500))
                .foregroundStyle(tone.text)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            EmptyView()
        }
        .foregroundStyle(tone.text)
        .obItem(item)
    }

    // MARK: Price

    /// One height for the price, the wait and the failure, so nothing jumps.
    private var price: some View {
        ZStack {
            if let product = flow.shop.yearly {
                amount(product)
            } else if flow.shop.state == .loading || flow.shop.state == .idle {
                placeholder
            } else {
                Text("The price could not be loaded.")
                    .font(.ob(m.r(1.65), 400))
                    .foregroundStyle(tone.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(height: m.r(7.7))
    }

    private func amount(_ product: Product) -> some View {
        VStack(spacing: m.r(0.3)) {
            HStack(alignment: .firstTextBaseline, spacing: m.r(0.7)) {
                Text(product.displayPrice)
                    .font(.ob(m.r(4.4), 750))
                    .tracking(-0.04 * m.r(4.4))
                    .foregroundStyle(tone.text)
                Text("/ year")
                    .font(.ob(m.r(2), 500))
                    .foregroundStyle(tone.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text("\(MembershipStore.monthlyPrice(of: product)) a month, billed yearly")
                .font(.ob(m.r(1.45), 400))
                .foregroundStyle(tone.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    private var placeholder: some View {
        VStack(spacing: m.r(1.2)) {
            Capsule().fill(tone.fill).frame(width: m.r(16), height: m.r(3.8))
            Capsule().fill(tone.fill).frame(width: m.r(20), height: m.r(1.4))
        }
        .accessibilityElement()
        .accessibilityLabel("Loading the price")
    }
}

/// What both price pages do once the plan is theirs: the lock opens, the ring
/// empties, and setup begins, or Home if that was done before.
struct OBPaidUnlock: ViewModifier {
    /// The offer page has no logo to open.
    let showsLogo: Bool

    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @State private var isOpening = false

    init(showsLogo: Bool) { self.showsLogo = showsLogo }

    func body(content: Content) -> some View {
        content.onChange(of: flow.signal) { _, signal in
            guard signal?.kind == .paid, !layer.isLeaving, !isOpening else { return }
            isOpening = true
            flow.answers.hasPaid = true
            flow.offerEndsAt = nil
            Task { await open() }
        }
    }

    private var isStillHere: Bool { !layer.isLeaving && flow.page == layer.page }

    private func open() async {
        // Lets a second purchase signal try again if they went back meanwhile.
        defer { isOpening = false }
        try? await Task.sleep(for: .milliseconds(260))
        guard isStillHere else { return }
        if showsLogo {
            OBFeedback.unlock()
            flow.dial.spring([.unlock: 1], 0.42, 0.6)
            flow.dial.spring([.visitCount: 0], 0.9, delay: 0.12)
            try? await Task.sleep(for: .seconds(1.05))
            guard isStillHere else { return }
        } else {
            OBFeedback.success()
        }
        flow.goOnPaid()
    }
}
