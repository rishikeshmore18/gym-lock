import SwiftUI

/// The brief moment between "the phone thinks you're at the gym" and "you are".
///
/// Most users should barely register this screen. It exists because entering a
/// geofence is not the same as arriving — a bus stopping outside would otherwise
/// hand somebody their apps back on the way past — so the phone waits a couple
/// of quiet minutes before believing it.
///
/// What the screen deliberately does *not* do is explain any of that. No timer,
/// no countdown, no "dwell check in progress". A number to watch would turn a
/// piece of background diligence into a task, and the user is meant to be
/// walking to a locker room, not supervising their phone.
struct ConfirmingArrivalView: View {
    let session: GymSession
    let gymName: String?
    let onSkipToTrouble: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.accentWash.opacity(0.6), Theme.canvas],
                startPoint: .top,
                endPoint: .center
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                MorningHeader(leadingSymbol: "mappin.and.ellipse")

                Spacer(minLength: 12)

                VStack(spacing: 22) {
                    HaloedGlyph(systemName: "mappin.and.ellipse", size: 96, isPulsing: true)
                        .frame(height: 195)

                    VStack(spacing: 8) {
                        Text("you're here.")
                            .font(.system(size: 38, weight: .bold))
                            .foregroundStyle(Theme.ink)

                        if let gymName {
                            Text(gymName)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                    }

                    // Three dots rather than a progress bar: it says "working"
                    // without inviting anyone to watch it finish.
                    HStack(spacing: 7) {
                        ForEach(0..<3, id: \.self) { index in
                            Circle()
                                .fill(Theme.accent.opacity(isPulsing ? 0.85 : 0.28))
                                .frame(width: 7, height: 7)
                                .animation(
                                    reduceMotion
                                        ? nil
                                        : .easeInOut(duration: 0.75)
                                            .repeatForever()
                                            .delay(Double(index) * 0.18),
                                    value: isPulsing
                                )
                        }
                    }

                    Text("confirming arrival…")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)

                    Text("you can put your phone away. your apps unlock on their own.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkTertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                }
                .padding(.horizontal, Theme.pageMargin)

                Spacer(minLength: 12)

                Button("having trouble?") {
                    Haptics.tap()
                    onSkipToTrouble()
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .padding(.bottom, 18)
            }
        }
        .task {
            guard !reduceMotion else { return }
            isPulsing = true
        }
    }
}
