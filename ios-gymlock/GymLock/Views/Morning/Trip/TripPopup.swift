import SwiftUI

/// Which popup the trip page is showing.
enum TripPopupKind: Equatable {
    /// The location permission is not what the trip needs.
    case location(TripLocationIssue)
    /// The trip is taking longer than the route said and the phone has not found the user.
    /// `canPhoto` is true when a saved gym photo can be matched.
    case cantSee(canPhoto: Bool)
    /// The phone can't confirm the user at the gym (weak signal in the gym area, or "i'm at the
    /// gym" found no fix): a photo can. `match` when it must match the saved gym photo.
    /// Always closable (Rishi, 2026-12-03): a mistaken tap goes straight back to the trip.
    case photo(match: Bool)

    var symbol: String {
        switch self {
        case .photo: "camera.fill"
        case .location(.whileUsing): "location"
        case .location: "location.slash"
        case .cantSee(let canPhoto): canPhoto ? "camera.fill" : "location.slash"
        }
    }

    var title: String {
        switch self {
        case .location(.off): TripCopy.locationOffTitle
        case .location(.preciseOff): TripCopy.preciseOffTitle
        case .location(.whileUsing): TripCopy.whileUsingTitle
        case .cantSee: TripCopy.cantSeeTitle
        case .photo: TripCopy.photoPopupTitle
        }
    }

    var body: String {
        switch self {
        case .location(.off): TripCopy.locationOffBody
        case .location(.preciseOff): TripCopy.preciseOffBody
        case .location(.whileUsing): TripCopy.whileUsingBody
        case .cantSee(let canPhoto): canPhoto ? TripCopy.cantSeePhotoBody : TripCopy.cantSeeNoPhotoBody
        case .photo(let match): match ? TripCopy.photoPopupMatchBody : TripCopy.photoPopupBody
        }
    }

    var primaryTitle: String {
        switch self {
        case .location: TripCopy.popupOpenSettings
        case .cantSee(let canPhoto): canPhoto ? TripCopy.photoButton : TripCopy.popupOk
        case .photo: TripCopy.photoButton
        }
    }

    /// The text button under the primary one. Nil for the single "ok".
    var secondaryTitle: String? {
        switch self {
        case .location: TripCopy.popupNotNow
        case .cantSee(let canPhoto): canPhoto ? TripCopy.popupNotNow : nil
        case .photo: TripCopy.popupNotNow
        }
    }
}

/// A light dim and a bottom card over the trip page. Rare and unhurried, so it
/// slides up (offset + opacity, easeOut 0.3 s); Reduce Motion is a 0.2 s fade.
/// The card plays no haptic of its own.
struct TripPopupLayer: View {
    let kind: TripPopupKind
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .transition(.opacity)
                .accessibilityHidden(true)

            card
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(reduceMotion ? .opacity : .offset(y: 48).combined(with: .opacity))
        }
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        let hasSecondary = kind.secondaryTitle != nil
        return VStack(alignment: .leading, spacing: 0) {
            Image(systemName: kind.symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.ink)
                .frame(width: 28, height: 28, alignment: .leading)
                .padding(.bottom, 14)
                .accessibilityHidden(true)

            Text(kind.title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(kind.body)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button(action: onPrimary) {
                Text(kind.primaryTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Theme.ink, in: .rect(cornerRadius: Theme.controlRadius))
                    .contentShape(.rect(cornerRadius: Theme.controlRadius))
            }
            .buttonStyle(TripPressStyle())
            .padding(.top, 24)

            if let secondary = kind.secondaryTitle {
                Button(action: onSecondary) {
                    Text(secondary)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, hasSecondary ? 8 : 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .stroke(Theme.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.05), radius: 16, x: 0, y: 6)
    }
}

/// What has already been offered this session, so a popup never comes back
/// after it was shown or dismissed.
enum TripPopupLedger {
    static var settingsShown: Set<UUID> = []
    static var cantSeeShown: Set<UUID> = []
}
