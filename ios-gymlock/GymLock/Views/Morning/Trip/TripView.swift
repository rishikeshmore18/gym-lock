import CoreLocation
import SwiftUI
import UIKit

/// The trip to the gym, as one page.
///
/// Replaces the countdown, the "let's go!!" departure screen and the
/// "confirming arrival" screen with a single live screen that follows the user
/// from the wake page's "Let's go" to the gym door: a live map of the real
/// route, one countdown to the gym time, and the arrival check. It changes in
/// place instead of swapping screens, so leaving home and arriving read as
/// moments of one trip.
///
/// Nothing here decides anything. The phase comes from the coordinator's route
/// (which comes from the session), departure and arrival are still detected by
/// `SessionLocationMonitor` and `GymArrivalMonitor`, and the deadline is the
/// session's own. `TripModel` only adds what is needed to draw: live position,
/// Apple's route and its distance and time.
///
/// Drawn in the Home card's style: Ridge (a live map over the mountain band) or
/// Matrix (the same map rebuilt in dots).
struct TripView: View {
    let session: GymSession
    let route: MorningRoute
    let gym: GymLocation
    let onLeft: () -> Void
    let onEnd: () -> Void
    /// A gym photo passed (weak signal at the gym, or "can't see you yet"). Carries the
    /// image data so the coordinator can keep a fingerprint; nothing is written here.
    let onPhotoVerified: (Data) -> Void
    let onAcknowledgeDeparture: () -> Void
    /// The trip page is on screen for this session (the router uses it to
    /// decide whether the verified finale plays before the fold into Home).
    let onShown: () -> Void
    let onHidden: () -> Void
    let onFinaleDone: () -> Void
    /// "i'm at the gym": asks the coordinator for one fresh fix.
    let onManualCheck: () async -> GymArrivalMonitor.ManualCheck
    /// How a gym photo is checked right now.
    let photoCheck: () -> GymSessionCoordinator.GymPhotoCheck

    @AppStorage(HeroCardStyle.storageKey) private var cardStyleRaw = HeroCardStyle.default.rawValue

    @State private var model: TripModel?
    /// The wake page sits on top on the first frame of a session that has not
    /// played it; the entry waits for its "Let's go".
    @State private var waitsForIntro: Bool
    @State private var entryStarted = false
    /// Where the gym camera was opened from. Nil while it is closed.
    @State private var cameraSource: CameraSource?
    /// How the open camera checks its photo, decided when it opens.
    @State private var cameraCheck: GymSessionCoordinator.GymPhotoCheck = .gear
    /// The popup over the page (location settings, or "can't see you yet").
    @State private var popup: TripPopupKind?
    /// "i'm at the gym" is waiting for a fix.
    @State private var isFinding = false
    /// "you're X from <gym>." for a few seconds after a far result.
    @State private var farLine: String?
    @State private var farTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The camera sits over the page from two doors: the weak-signal panel
    /// (`.arrivalTrouble`) and the "can't see you yet" popup (on the way).
    private enum CameraSource: Equatable {
        case panel
        case popup
    }

    init(
        session: GymSession,
        route: MorningRoute,
        gym: GymLocation,
        onLeft: @escaping () -> Void,
        onEnd: @escaping () -> Void,
        onPhotoVerified: @escaping (Data) -> Void,
        onAcknowledgeDeparture: @escaping () -> Void,
        onShown: @escaping () -> Void,
        onHidden: @escaping () -> Void,
        onFinaleDone: @escaping () -> Void,
        onManualCheck: @escaping () async -> GymArrivalMonitor.ManualCheck,
        photoCheck: @escaping () -> GymSessionCoordinator.GymPhotoCheck
    ) {
        self.session = session
        self.route = route
        self.gym = gym
        self.onLeft = onLeft
        self.onEnd = onEnd
        self.onPhotoVerified = onPhotoVerified
        self.onAcknowledgeDeparture = onAcknowledgeDeparture
        self.onShown = onShown
        self.onHidden = onHidden
        self.onFinaleDone = onFinaleDone
        self.onManualCheck = onManualCheck
        self.photoCheck = photoCheck
        _waitsForIntro = State(initialValue: route == .countdown && WakeIntroLedger.isEligible(session, route: .countdown))
    }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            if let model {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    page(model: model, frame: frame(at: context.date, model: model))
                        // The travel time is up and the phone still has not found the user.
                        .onChange(of: cantSeeDue(at: context.date, model: model)) { _, due in
                            if due { openCantSee() }
                        }
                }
            }
        }
        // The "I'm up" wake page when missions are off, over the first frame.
        // Its capsule ("Let's go") closes it onto the trip, which then plays
        // its entry.
        .overlay {
            WakeIntroPresenter(session: session, route: .countdown) { _ in
                startEntry()
            }
        }
        // The camera is a layer over this page, not a cover, so the dwell and
        // the map keep running underneath it.
        .overlay {
            if cameraSource != nil {
                GymPhotoCameraView(
                    gymName: gym.name,
                    check: cameraCheck,
                    onClose: { cameraSource = nil },
                    onVerified: { data in
                        cameraSource = nil
                        onPhotoVerified(data)
                    }
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.2 : 0.25), value: cameraSource)
        // Location settings and "can't see you yet" rise over the page (never while the camera is open).
        .overlay {
            if let popup {
                TripPopupLayer(
                    kind: popup,
                    onPrimary: { primaryTapped(popup) },
                    onSecondary: { self.popup = nil }
                )
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.2 : 0.3), value: popup)
        // GPS stayed too weak in the gym area: offer the photo, closable.
        .onChange(of: route == .arrivalTrouble, initial: true) { _, isTrouble in
            if isTrouble { openPhotoPopup() }
        }
        .onChange(of: route) { _, newRoute in
            // GPS came back on its own: the session left `.arrivalTrouble`.
            if cameraSource == .panel && newRoute != .arrivalTrouble { cameraSource = nil }
            if case .photo = popup, newRoute != .arrivalTrouble, newRoute != .countdown, newRoute != .departed {
                popup = nil
            }
            // Arrived (the finale plays next): nothing to photograph any more.
            if newRoute == .gymSuccess {
                cameraSource = nil
                popup = nil
            }
        }
        // The permission is not what the trip needs: say so once, after the
        // wake page's "Let's go", when the trip page first shows.
        .onChange(of: settingsIssue, initial: true) { _, issue in
            if let issue { openLocationPopup(issue) }
        }
        .onAppear {
            if model == nil {
                let fresh = TripModel(gym: gym.coordinate)
                model = fresh
                fresh.start()
            }
            onShown()
            if !waitsForIntro { startEntry() }
        }
        .onDisappear {
            model?.stop()
            farTask?.cancel()
            #if DEBUG
            // A parked GPS-case test ends with its trip page, so a real morning gets real GPS.
            if TripSimulation.shared.gpsCase != nil { TripSimulation.shared.stop() }
            #endif
            onHidden()
        }
        // The departure moment is a change on this page, not a screen: once it
        // has played, the router goes back to the plain trip.
        .task(id: route) {
            guard route == .departed else { return }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            onAcknowledgeDeparture()
        }
    }

    @ViewBuilder
    private func page(model: TripModel, frame: TripFrame) -> some View {
        let actions = TripActions(left: onLeft, end: onEnd, takePhoto: { openCamera(.panel) }, imHere: imHere, finaleDone: onFinaleDone)
        if HeroCardStyle(rawValue: cardStyleRaw) == .matrix {
            MatrixTripView(model: model, frame: frame, actions: actions)
        } else {
            RidgeTripView(model: model, frame: frame, actions: actions)
        }
    }

    // MARK: - Derived

    private var phase: TripPhase {
        switch route {
        // A weak signal at the gym is not a takeover any more: the trip page stays, with the
        // photo popup over it and "i'm at the gym" under it (Rishi, 2026-12-03).
        case .arrivalTrouble: .onTheWay
        case .confirmingArrival: .verifying
        case .gymSuccess: .verified
        default: session.departedAt == nil ? .atHome : .onTheWay
        }
    }

    private func frame(at now: Date, model: TripModel) -> TripFrame {
        let phase = self.phase
        let voice = SessionVoice(session: self.session)
        let session = self.session
        return TripFrame(
            phase: phase,
            remaining: session.remaining(at: now),
            gymBy: session.deadline.map { TimeOfDay(from: $0).displayString },
            distanceLine: TripFormat.distanceLine(metres: model.remainingDistance, seconds: model.remainingTime),
            gymName: gym.name,
            heading: voice.windowHeading(hasLeft: phase.hasLeft),
            support: voice.windowSupport(hasLeft: phase.hasLeft),
            entryStarted: entryStarted,
            needsPhoto: false,
            verifyProgress: { date in Self.verifyProgress(session: session, at: date) },
            note: note(at: now, model: model, phase: phase),
            isFinding: isFinding
        )
    }

    /// The quiet line in the support block: the far result for a few seconds,
    /// otherwise the weak-signal line. Only while on the way.
    private func note(at now: Date, model: TripModel, phase: TripPhase) -> TripNote? {
        guard phase == .onTheWay else { return nil }
        if let farLine { return TripNote(text: farLine, showsIcon: false) }
        // While "finding you…" runs, say how long it can take (Rishi, 2026-12-03).
        if isFinding { return TripNote(text: TripCopy.findingHint(seconds: Int(ArrivalTuning.manualFixTimeout)), showsIcon: false) }
        if model.isSignalWeak(at: now) { return TripNote(text: TripCopy.weakSignal, showsIcon: true) }
        return nil
    }

    // MARK: - Popups and the camera

    /// The permission problem to show, once the trip page has really started.
    private var settingsIssue: TripLocationIssue? {
        entryStarted ? model?.locationIssue : nil
    }

    private func openLocationPopup(_ issue: TripLocationIssue) {
        guard popup == nil, cameraSource == nil, phase == .atHome || phase == .onTheWay else { return }
        guard !TripPopupLedger.settingsShown.contains(session.id) else { return }
        TripPopupLedger.settingsShown.insert(session.id)
        showPopupSoon(.location(issue))
    }

    /// True once on the way, no gym area seen yet, the signal is weak and the route's own
    /// travel time plus five minutes has passed since leaving.
    private func cantSeeDue(at now: Date, model: TripModel) -> Bool {
        guard phase == .onTheWay, route != .arrivalTrouble, popup == nil, cameraSource == nil, !isFinding else { return false }
        guard !TripPopupLedger.cantSeeShown.contains(session.id) else { return false }
        guard model.isSignalWeak(at: now) else { return false }
        #if DEBUG
        if TripSimulation.shared.gpsCase?.travelTimeUp == true { return true }
        #endif
        guard let departedAt = session.departedAt, model.routeTravelTime > 0 else { return false }
        return now >= departedAt.addingTimeInterval(model.routeTravelTime + 5 * 60)
    }

    private func openCantSee() {
        guard popup == nil, cameraSource == nil else { return }
        guard !TripPopupLedger.cantSeeShown.contains(session.id) else { return }
        TripPopupLedger.cantSeeShown.insert(session.id)
        var canPhoto = false
        if case .matchGym = photoCheck() { canPhoto = true }
        showPopupSoon(.cantSee(canPhoto: canPhoto))
    }

    /// A short beat after the page shows, so the popup does not land mid-entry.
    private func showPopupSoon(_ kind: TripPopupKind) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard popup == nil, cameraSource == nil else { return }
            popup = kind
        }
    }

    private func primaryTapped(_ kind: TripPopupKind) {
        switch kind {
        case .location:
            Haptics.tap()
            popup = nil
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        case .cantSee(let canPhoto):
            popup = nil
            if canPhoto { openCamera(.popup) }
        case .photo:
            popup = nil
            openCamera(.popup)
        }
    }

    /// The closable photo popup: after "i'm at the gym" found no fix, or when GPS stayed too
    /// weak in the gym area. "not now" goes back to the trip; "i'm at the gym" brings it back.
    private func openPhotoPopup() {
        guard cameraSource == nil, !isFinding else { return }
        var match = false
        if case .matchGym = photoCheck() { match = true }
        popup = .photo(match: match)
    }

    private func openCamera(_ source: CameraSource) {
        cameraCheck = photoCheck()
        cameraSource = source
    }

    /// "i'm at the gym". A fix inside the gym area verifies at once (the coordinator moves the
    /// route); far away shows the distance; no fix offers the closable photo popup. Nothing
    /// changes in the session until a photo passes, so a mistaken tap costs nothing.
    private func imHere() {
        guard !isFinding else { return }
        isFinding = true
        farTask?.cancel()
        farLine = nil
        Task {
            let began = Date()
            let result = await onManualCheck()
            // Keep "finding you…" up long enough to read, even when the answer is instant.
            let shown = Date().timeIntervalSince(began)
            if shown < 0.8 { try? await Task.sleep(for: .seconds(0.8 - shown)) }
            isFinding = false
            switch result {
            case .far(let metres): showFar(metres)
            case .noFix: openPhotoPopup()
            case .confirmed: break
            }
        }
    }

    private func showFar(_ metres: CLLocationDistance) {
        Haptics.tap()
        let name = gym.name.isEmpty ? TripCopy.farGymFallback : gym.name
        farLine = TripCopy.farFromGym(TripFormat.distance(metres), gym: name)
        farTask?.cancel()
        farTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            farLine = nil
        }
    }

    /// How far through the two-minute check, from the session's own candidate
    /// time. The debug demo shortens it.
    private static func verifyProgress(session: GymSession, at date: Date) -> Double {
        #if DEBUG
        if let demo = TripSimulation.shared.dwellProgress { return demo }
        #endif
        if session.gymArrivalVerified { return 1 }
        return session.dwellProgress(at: date)
    }

    private func startEntry() {
        guard !entryStarted else { return }
        entryStarted = true
        #if DEBUG
        TripSimulation.shared.tripDidStart()
        #endif
    }
}
