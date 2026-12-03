import CoreLocation
import SwiftUI

/// Where the trip stands. Derived by `TripView` from the session's route, never stored.
enum TripPhase: Equatable {
    /// The window is open and the phone has not seen the user leave yet.
    case atHome
    /// Left home (detected or "I've left"), not at the gym yet.
    case onTheWay
    /// Inside the gym area, the two-minute dwell is running.
    case verifying
    /// Arrival confirmed. Plays the short finale, then the arrival screen takes over.
    case verified

    var hasLeft: Bool { self != .atHome }
}

/// Everything a trip style draws that is not map geometry, already derived and
/// already worded. The styles only lay it out and animate it.
struct TripFrame {
    var phase: TripPhase
    /// Seconds to the session deadline (the gym time). Never negative.
    var remaining: TimeInterval
    /// The gym time, e.g. "15:51". Nil when the session has no deadline.
    var gymBy: String?
    /// "2.4 km · 9 min", "850 m", or nil when there is no route yet.
    var distanceLine: String?
    var gymName: String?
    /// SessionVoice heading and support line for this phase.
    var heading: String
    var support: String
    /// True once the style should play its entry: straight away, or after the
    /// wake page's "Let's go" when that page is on top.
    var entryStarted: Bool
    /// True while GPS is too weak at the gym and the panel asks for a gym photo.
    /// The phase stays `.verifying`; the panel only swaps its content.
    var needsPhoto: Bool
    /// 0...1 through the two-minute dwell. Read it with the frame's own date.
    var verifyProgress: (Date) -> Double
    /// The quiet line in the spare support line while on the way: the weak-signal
    /// line, or "you're X from <gym>." after "i'm at the gym". Nil shows nothing.
    var note: TripNote?
    /// "i'm at the gym" is waiting for a fresh fix.
    var isFinding: Bool

    /// Seconds of dwell still to go at `date`.
    func verifySecondsLeft(at date: Date) -> Int {
        Int((ArrivalTuning.dwellSeconds * (1 - verifyProgress(date))).rounded(.up))
    }
}

/// The doors out of the trip screen.
struct TripActions {
    /// "I've left": the manual fallback when the phone has not noticed yet.
    var left: () -> Void
    /// "End": the can't-today flow.
    var end: () -> Void
    /// "take a photo" on the weak-signal panel: opens the gym camera.
    var takePhoto: () -> Void
    /// "i'm at the gym" on the status row: asks for one fresh fix now.
    var imHere: () -> Void
    /// The verified finale has finished; show the arrival screen.
    var finaleDone: () -> Void
}

/// Words shared by both styles. Exact copy lives here so the two never drift.
enum TripCopy {
    static let youreHere = "you're here."
    static let verifying = "verifying"
    static let verified = "verified"
    static let stayInside = "stay inside for 2 minutes. your apps unlock on their own."
    static let unlocked = "apps unlocked. go train."
    static let leftButton = "I've left"
    static let statusLeft = "left home"
    static let statusNext = "gym next"
    // The photo popup (Rishi, 2026-12-03: a closable popup, never a dead end).
    static let photoPopupTitle = "can't confirm you're here."
    static let photoPopupBody = "the signal is weak. snap a machine or some weights to unlock your apps."
    static let photoPopupMatchBody = "snap the same spot as your gym photo to unlock your apps."
    static let photoHeading = "snap your gym."
    static let photoSupport = "the signal is weak in here. a photo of a machine or weights unlocks your apps."
    static let photoButton = "take a photo"
    static let cameraTitle = "take a photo"
    static let cameraHint = "fit a machine or weights in the frame"
    static let cameraChecking = "checking photo"
    static let cameraFailed = "couldn't spot gym gear. try again."
    static let cameraOff = "camera is off. turn it on in settings."
    static func gymBy(_ time: String) -> String { "gym by \(time)" }

    // The manual way in, and the location cases.
    static let weakSignal = "signal is weak. still tracking."
    static let hereButton = "i'm at the gym"
    static let hereFinding = "finding you…"
    /// Under "finish the trip." while "finding you…" runs.
    static func findingHint(seconds: Int) -> String { "this can take up to \(seconds) seconds." }
    static let hereHint = "checks your location now"
    static func farFromGym(_ distance: String, gym: String) -> String { "you're \(distance) from \(gym)." }
    static let farGymFallback = "the gym"
    static let cameraMatchHint = "match your gym photo"
    static let cameraMatchFailed = "doesn't look like your gym. try again."

    static let popupOpenSettings = "open settings"
    static let popupNotNow = "not now"
    static let popupOk = "ok"
    static let locationOffTitle = "location is off."
    static let locationOffBody = "GymLock can't see you reach the gym. turn on location for GymLock."
    static let preciseOffTitle = "precise location is off."
    static let preciseOffBody = "GymLock only sees a rough area, so it can't tell you're at the gym. turn on precise location."
    static let whileUsingTitle = "location is set to while using."
    static let whileUsingBody = "set it to always, so your apps unlock when you walk in."
    static let cantSeeTitle = "can't see you yet."
    static let cantSeePhotoBody = "if you're at the gym, snap the same spot as your gym photo."
    static let cantSeeNoPhotoBody = "keep going. your apps unlock when the phone finds you at the gym."
}

enum TripFormat {
    /// "34:20", "07:05", "127:00".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// "1:42" for the dwell.
    static func short(_ seconds: Int) -> String {
        let total = max(0, seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let minutes = total / 60
        return minutes >= 1 ? "\(minutes) minutes" : "\(total) seconds"
    }

    /// "2.4 km · 9 min" or "1.5 mi · 9 min", following the phone's unit system.
    /// The time is left off when it is not known.
    static func distanceLine(metres: CLLocationDistance?, seconds: TimeInterval?) -> String? {
        guard let metres else { return nil }
        var parts = [distance(metres)]
        if let seconds {
            parts.append("\(max(1, Int((seconds / 60).rounded(.up)))) min")
        }
        return parts.joined(separator: " · ")
    }

    static func distance(_ metres: CLLocationDistance) -> String {
        if Locale.current.measurementSystem == .metric {
            if metres < 1_000 { return "\(max(10, Int((metres / 10).rounded()) * 10)) m" }
            return String(format: "%.1f km", metres / 1_000)
        }
        let feet = metres * 3.28084
        if feet < 1_000 { return "\(max(10, Int((feet / 10).rounded()) * 10)) ft" }
        return String(format: "%.1f mi", metres / 1_609.344)
    }
}

/// The one ink button of the trip screen. Ink fill, white label (UI-RULES §1).
struct TripPrimaryButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Theme.ink, in: .rect(cornerRadius: Theme.controlRadius))
            .contentShape(.rect(cornerRadius: Theme.controlRadius))
        }
        .buttonStyle(TripPressStyle())
    }
}

/// The light button for the dark verify panels: surface fill, ink label. Opening
/// the camera is not the shutter, so it plays no haptic of its own.
struct TripLightButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius))
            .contentShape(.rect(cornerRadius: Theme.controlRadius))
        }
        .buttonStyle(TripPressStyle())
    }
}

/// Press feedback for the trip's own buttons: a short scale, asymmetric (UI-RULES §5.6).
struct TripPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(
                configuration.isPressed
                    ? Animation.spring(response: 0.18, dampingFraction: 1)
                    : Animation.spring(response: 0.28, dampingFraction: 0.58),
                value: configuration.isPressed
            )
    }
}

/// A quiet one-line note under the heading while on the way.
struct TripNote: Equatable {
    var text: String
    var showsIcon: Bool
}

/// Draws a `TripNote` in the spare support line. It sits as an overlay, so it
/// never moves other content, and fades in and out (opacity 0.2 s, easeOut).
/// The last text stays on screen while it fades out.
struct TripNoteLine: View {
    let note: TripNote?
    @State private var shown: TripNote?

    var body: some View {
        let current = note ?? shown
        HStack(spacing: 5) {
            if current?.showsIcon == true {
                Image(systemName: "location.slash")
                    .font(.system(size: 13, weight: .medium))
            }
            Text(current?.text ?? "")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        // Its own natural width: the line it sits under can be shorter than it
        // ("finish the trip."), which truncated it to "signal is wea…".
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(Theme.inkSecondary)
        .opacity(note == nil ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: note)
        .onChange(of: note, initial: true) { _, new in
            if let new { shown = new }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(note == nil)
    }
}

/// "left home | gym next" with the "i'm at the gym" button beside it. On a
/// narrow phone the button drops to a second line, centred.
struct TripStatusRow: View {
    var isFinding = false
    var onHere: () -> Void = {}

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                status
                hereButton(hintAlignment: .bottomTrailing)
            }
            .fixedSize()
            .frame(height: 56)

            VStack(spacing: 6) {
                status
                hereButton(hintAlignment: .bottom)
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    private var status: some View {
        HStack(spacing: 14) {
            Text(TripCopy.statusLeft)
            Rectangle().fill(Theme.ink.opacity(0.28)).frame(width: 1, height: 16)
            Text(TripCopy.statusNext)
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// Both labels sit in one ZStack so the button is always as wide as the
    /// longer one and never jumps when it switches.
    /// Right under the button while "finding you…" runs, so the wait is explained where the
    /// eye already is (Rishi, 2026-12-03). An overlay below the button: nothing else moves.
    private func findingHint(alignment: Alignment) -> some View {
        Text(TripCopy.findingHint(seconds: Int(ArrivalTuning.manualFixTimeout)))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.inkSecondary)
            .lineLimit(1)
            .fixedSize()
            .offset(y: 20)
            .opacity(isFinding ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: isFinding)
            .allowsHitTesting(false)
            .accessibilityHidden(!isFinding)
    }

    private func hereButton(hintAlignment: Alignment) -> some View {
        Button {
            Haptics.tap()
            onHere()
        } label: {
            ZStack {
                idleLabel.opacity(isFinding ? 0 : 1)
                findingLabel.opacity(isFinding ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 2)
            // 44 pt hit target around the 40 pt capsule.
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(TripPressStyle())
        .disabled(isFinding)
        .animation(.easeOut(duration: 0.15), value: isFinding)
        .accessibilityLabel(TripCopy.hereButton)
        .accessibilityHint(TripCopy.hereHint)
        .overlay(alignment: hintAlignment) { findingHint(alignment: hintAlignment) }
    }

    private var idleLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(TripCopy.hereButton)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.inkTertiary)
        }
        .foregroundStyle(Theme.ink)
    }

    private var findingLabel: some View {
        HStack(spacing: 6) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(Theme.ink)
                .scaleEffect(0.6)
                .frame(width: 13, height: 13)
            Text(TripCopy.hereFinding)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.ink)
    }
}
