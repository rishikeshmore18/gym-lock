import Foundation
import StoreKit
import SwiftUI

/// The lower price, shown once, for five minutes.
struct OBOfferPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm
    /// Kept so the ring does not drop to zero while the page leaves.
    @State private var endsAt: Date?
    @State private var isStruck = false
    @State private var hasRisen = false

    var body: some View {
        OBPageBody {
            Spacer(minLength: 0)
            countdown
                .frame(maxWidth: .infinity)
                .obItem(0)
            Spacer(minLength: 0)
            OBHeadline(title, item: 1)
            OBParagraph("The same plan, at a lower price. You see this once. When the time ends, it’s gone.", item: 2)
                .padding(.top, m.r(1.2))
            Spacer(minLength: 0)
            prices
                .frame(maxWidth: .infinity)
                .padding(.bottom, m.r(1.4))
                .obItem(3)
        }
        .onAppear { endsAt = flow.offerEndsAt }
        .task { await reveal() }
        .modifier(OBPaidUnlock(showsLogo: false))
    }

    private var title: String {
        let name = flow.answers.trimmedName
        return name.isEmpty ? "One more option." : "One more option, \(name)."
    }

    // MARK: The five minutes

    private var countdown: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            ring(at: context.date)
                .onChange(of: context.date, initial: true) { _, now in check(now) }
        }
    }

    private func ring(at now: Date) -> some View {
        let end = endsAt ?? flow.offerEndsAt ?? now
        let left = min(OBFlow.offerLength, max(0, end.timeIntervalSince(now)))
        let seconds = Int(left.rounded(.up))
        let clock = String(format: "%d:%02d", seconds / 60, seconds % 60)
        let line = m.r(0.5)
        return ZStack {
            Circle().stroke(tone.hairline, lineWidth: line)
            Circle()
                .trim(from: 0, to: CGFloat(left / OBFlow.offerLength))
                .stroke(tone.text, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: m.r(14), height: m.r(14))
        .frame(width: m.r(15), height: m.r(15))
        .overlay {
            Text(clock)
                .font(.ob(m.r(3.6), 700))
                .tracking(-0.02 * m.r(3.6))
                .monospacedDigit()
                .foregroundStyle(tone.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time left")
        .accessibilityValue(clock)
    }

    /// Never ends while the App Store sheet is up or after a purchase.
    private func check(_ now: Date) {
        guard !layer.isLeaving, flow.page == .offer, !flow.shop.isBusy,
              !flow.answers.hasPaid, flow.signal?.kind != .paid
        else { return }
        // The App Store answered, and this price is not among its answers.
        let isGone = flow.shop.offer == nil && (flow.shop.state == .loaded || flow.shop.state == .unavailable)
        if let end = flow.offerEndsAt, end > now, !isGone { return }
        Task { flow.endOffer(message: "The lower price has ended.") }
    }

    // MARK: The two prices

    private var prices: some View {
        VStack(spacing: 0) {
            oldPrice
            newPrice
                .opacity(hasRisen ? 1 : 0)
                .offset(y: hasRisen || calm ? 0 : m.px(18))
        }
    }

    private var oldPrice: some View {
        Text(flow.shop.yearly?.displayPrice ?? " ")
            .font(.ob(m.r(2.2), 600))
            .foregroundStyle(tone.secondary)
            .overlay {
                if flow.shop.yearly != nil { strike }
            }
            .accessibilityLabel(flow.shop.yearly.map { "Was \($0.displayPrice)" } ?? "")
    }

    private var strike: some View {
        GeometryReader { proxy in
            tone.text
                .frame(width: proxy.size.width + m.r(0.8), height: m.r(0.22))
                .scaleEffect(x: isStruck ? 1 : 0, anchor: .leading)
                .offset(x: -m.r(0.4), y: proxy.size.height * 0.52)
        }
        .accessibilityHidden(true)
    }

    private var newPrice: some View {
        HStack(alignment: .firstTextBaseline, spacing: m.r(0.7)) {
            Text(flow.shop.offer?.displayPrice ?? " ")
                .font(.ob(m.r(4.4), 750))
                .tracking(-0.04 * m.r(4.4))
                .foregroundStyle(tone.text)
            if flow.shop.offer != nil {
                Text("/ year")
                    .font(.ob(m.r(2), 500))
                    .foregroundStyle(tone.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }

    private func reveal() async {
        withAnimation(.ob(0.4, delay: 0.75, calm: calm)) { isStruck = true }
        withAnimation(.ob(0.5, 0.8, delay: 1.05, calm: calm)) { hasRisen = true }
        try? await Task.sleep(for: .seconds(1.08))
        guard !Task.isCancelled, !layer.isLeaving else { return }
        OBFeedback.tap()
    }
}
