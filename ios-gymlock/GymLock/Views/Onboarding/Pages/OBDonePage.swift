import SwiftUI

/// The last page: the ring with its first visit lit, then Home.
struct OBDonePage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m

    var body: some View {
        VStack(spacing: m.r(2)) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: m.r(27))
                .accessibilityHidden(true)
                .obAnchor(.visitRing)
            OBHeadline(title, style: OBTextStyle(size: 3.7, alignment: .center), item: 0)
        }
        .padding(.horizontal, m.r(2.6))
        .frame(width: m.column)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { arrive() }
        .task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, !layer.isLeaving, flow.page == .done else { return }
            flow.finish()
        }
    }

    private var title: String {
        let day = flow.answers.nextDayInSentence()
        let name = flow.answers.trimmedName
        return name.isEmpty ? "See you \(day)." : "See you \(day), \(name)."
    }

    private func arrive() {
        OBFeedback.success()
        flow.dial.set(.yaw, 0.9)
        flow.dial.set(.unlock, 0)
        flow.dial.spring([.yaw: 0], 1.4, 0.5)
        flow.dial.set(.visitCount, 0)
        flow.dial.spring([.visitCount: 1], 0.6, delay: 0.7)
    }
}
