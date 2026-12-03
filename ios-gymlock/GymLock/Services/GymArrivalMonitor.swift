import CoreLocation
import Observation

/// Watches for the user actually arriving at their gym.
///
/// This is the single most consequential piece of automation in the product: it
/// is what unlocks the user's apps without them touching the phone. That makes
/// both failure modes expensive, and they pull in opposite directions.
///
/// - **A false positive** unlocks Instagram while the user is still at home, and
///   the product silently stops working.
/// - **A false negative** leaves someone standing in their gym with their apps
///   locked and no idea why, which is worse.
///
/// The design threads that needle in three steps:
///
/// 1. **Region entry is only a candidate.** iOS geofences are coarse and fire
///    from a surprising distance.
/// 2. **Fixes are quality-gated.** A position reported as accurate to 500 m
///    cannot distinguish a gym from the café next door, so it is discarded
///    rather than trusted.
/// 3. **A short dwell confirms it.** Driving past does not unlock anything.
///
/// If none of that succeeds within the timeout, the monitor reports honest
/// failure and the app offers a way out. It never guesses.
@Observable
@MainActor
final class GymArrivalMonitor: NSObject {
    enum Availability: Equatable {
        case unknown
        case ready
        /// Granted only while the app is open. Region monitoring will not wake
        /// the app, so arrival is detected on next foreground instead.
        case whenInUseOnly
        case denied
        case unsupported
    }

    /// Where confirmation currently stands.
    enum Phase: Equatable {
        case idle
        /// Watching the geofence; nothing has happened yet.
        case armed
        /// Inside the region, running the dwell check.
        case confirming(since: Date)
        /// Confirmed.
        case arrived
        /// Could not be established. Carries a plain-language reason.
        case trouble(String)
    }

    private(set) var availability: Availability = .unknown
    private(set) var phase: Phase = .idle
    /// Best recent accuracy in metres, for the debug panel only.
    private(set) var lastAccuracy: Double?
    private(set) var lastDistance: Double?

    private let manager = CLLocationManager()
    private var gym: GymLocation?
    private var onArrival: (() -> Void)?
    private var onCandidate: (() -> Void)?
    private var onTrouble: ((String) -> Void)?

    /// Arrival with no session watching: a gym visit with no alarm (FLOW,
    /// Flow 3). Carries whether it began from a state check (already inside
    /// when monitoring started) rather than a real entry.
    var onUnscheduledArrival: ((_ fromStateCheck: Bool) -> Void)?
    /// Every region crossing after arrival, so time at the gym and leaving
    /// can be worked out. Set once, for the life of the app.
    var onRegionExit: ((Date) -> Void)?
    var onRegionEntry: ((Date) -> Void)?
    /// Whether the candidate being confirmed came from a state check.
    private(set) var candidateFromStateCheck = false

    private var dwellTask: Task<Void, Never>?
    private var startedConfirmingAt: Date?
    private var confirmationDeadline: Date?
    /// While the trip page asks for a gym photo, the phone keeps listening for a good fix
    /// until this time. A fix that lands first confirms the arrival on its own
    /// (Rishi, 2026-11-30: the photo popup goes away when GPS comes back).
    private var keepTryingUntil: Date?
    /// iOS reported the phone inside the gym area this morning (a region entry or a state
    /// check), not just the user's own "i'm at the gym" tap. A gym photo then only has to show
    /// gym gear; without it, the photo must match the user's saved gym photo when one exists.
    private(set) var sawGymArea = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    // MARK: - Availability

    var canDetectArrival: Bool {
        availability == .ready || availability == .whenInUseOnly
    }

    /// True when the OS will wake the app for a geofence crossing.
    ///
    /// Without Always authorisation the user has to open GymLock for arrival to
    /// register, so the UI needs to know which world it is in.
    var canDetectInBackground: Bool { availability == .ready }

    func refreshAvailability() {
        guard CLLocationManager.locationServicesEnabled(),
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
        else {
            availability = .unsupported
            return
        }

        switch manager.authorizationStatus {
        case .authorizedAlways: availability = .ready
        case .authorizedWhenInUse: availability = .whenInUseOnly
        case .denied, .restricted: availability = .denied
        default: availability = .unknown
        }
    }

    func requestWhenInUse() {
        manager.requestWhenInUseAuthorization()
    }

    /// Asks to upgrade to Always.
    ///
    /// Requested contextually — after the user has picked a gym and can see why
    /// it matters — rather than in a cold prompt at launch.
    func requestAlways() {
        manager.requestAlwaysAuthorization()
    }

    // MARK: - Monitoring

    /// Registers the long-lived geofence around the gym.
    ///
    /// Kept armed between sessions rather than started per morning: region
    /// monitoring survives app termination and reboot, which is precisely what
    /// makes arrival detection work without the user opening anything.
    func arm(for gym: GymLocation) {
        refreshAvailability()
        self.gym = gym

        guard canDetectArrival else { return }

        // The dwell check has to run in the background for a visit with no
        // alarm, which the location background mode allows with Always.
        manager.allowsBackgroundLocationUpdates = canDetectInBackground

        // Replace rather than add, so changing gym cannot leave the old fence
        // running and unlocking apps at a place the user no longer trains.
        disarmRegions()
        manager.startMonitoring(for: gym.region())

        if case .idle = phase { phase = .armed }
    }

    func disarm() {
        dwellTask?.cancel()
        dwellTask = nil
        disarmRegions()
        manager.stopUpdatingLocation()
        gym = nil
        phase = .idle
        startedConfirmingAt = nil
        confirmationDeadline = nil
        onArrival = nil
        onCandidate = nil
        onTrouble = nil
    }

    private func disarmRegions() {
        for region in manager.monitoredRegions where region.identifier.hasPrefix("gymlock.gym.") {
            manager.stopMonitoring(for: region)
        }
    }

    /// Begins watching for arrival during an active session.
    func beginWatching(
        gym: GymLocation,
        onCandidate: @escaping () -> Void,
        onArrival: @escaping () -> Void,
        onTrouble: @escaping (String) -> Void
    ) {
        self.onCandidate = onCandidate
        self.onArrival = onArrival
        self.onTrouble = onTrouble
        sawGymArea = false

        // An arrival noticed earlier with nobody watching must not stop this
        // session from confirming its own.
        if case .arrived = phase { phase = .armed }
        arm(for: gym)

        // The user may already be standing in the gym — they might have opened
        // the app on the way in, or beaten their own alarm. A geofence only
        // fires on a *crossing*, so an explicit state request is the only way to
        // notice somebody who is already inside.
        manager.requestState(for: gym.region())
        manager.startUpdatingLocation()
    }

    /// Drops the session's callbacks when its morning ends, so a later
    /// arrival is treated as a visit with no alarm. The region stays armed.
    func endWatching() {
        // The morning is over: stop the quiet retry that was running behind the photo popup.
        if case .trouble = phase, keepTryingUntil != nil { stopTrying() }
        onCandidate = nil
        onArrival = nil
        onTrouble = nil
    }

    /// Restores confirmation after a relaunch that happened mid-dwell.
    func resumeConfirming(since candidateAt: Date) {
        guard gym != nil else { return }
        startedConfirmingAt = candidateAt
        phase = .confirming(since: candidateAt)
        confirmationDeadline = Date().addingTimeInterval(ArrivalTuning.confirmationTimeout)
        manager.startUpdatingLocation()
        startDwellCheck()
    }

    // MARK: - Confirmation

    private func noteCandidate(fromStateCheck: Bool = false, manual: Bool = false) {
        guard gym != nil else { return }
        guard startedConfirmingAt == nil else { return }
        // Already confirmed and not left since: nothing new to confirm.
        if case .arrived = phase { return }
        if !manual { sawGymArea = true }

        let now = Date()
        candidateFromStateCheck = fromStateCheck
        startedConfirmingAt = now
        confirmationDeadline = now.addingTimeInterval(ArrivalTuning.confirmationTimeout)
        phase = .confirming(since: now)

        manager.startUpdatingLocation()
        onCandidate?()
        startDwellCheck()
    }

    /// Polls position for the dwell period.
    ///
    /// Sampling rather than trusting one fix: a single reading at the moment of
    /// region entry is exactly the reading most likely to be wrong, because the
    /// radio has usually only just woken up.
    private func startDwellCheck() {
        dwellTask?.cancel()
        dwellTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(ArrivalTuning.samplePeriod))
                guard let self else { return }
                await MainActor.run { self.evaluateDwell() }
            }
        }
    }

    private func evaluateDwell() {
        guard let gym, let since = startedConfirmingAt else { return }

        if let deadline = confirmationDeadline, Date() >= deadline {
            weakSignal()
            return
        }
        if let until = keepTryingUntil, Date() >= until {
            stopTrying()
            return
        }

        guard let location = manager.location else { return }

        let accuracy = location.horizontalAccuracy
        lastAccuracy = accuracy

        // A negative accuracy means the fix is invalid; a huge one means it is
        // useless. Neither is evidence of anything, so neither is acted on —
        // the loop simply waits for a better sample.
        guard accuracy > 0, accuracy <= ArrivalTuning.maximumAcceptableAccuracy else { return }

        let distance = gym.distance(from: location)
        lastDistance = distance

        // Drifting well outside the radius mid-dwell means they were passing,
        // not arriving. Reset to armed and wait for a real entry. Not while the
        // photo popup is up: the session is already waiting on the user there,
        // and only a fix inside the gym area is acted on.
        guard distance <= gym.radius + ArrivalTuning.dwellTolerance else {
            if keepTryingUntil == nil { resetToArmed() }
            return
        }

        guard Date().timeIntervalSince(since) >= ArrivalTuning.dwellSeconds else { return }

        confirmArrival()
    }

    private func confirmArrival() {
        dwellTask?.cancel()
        dwellTask = nil
        keepTryingUntil = nil
        manager.stopUpdatingLocation()
        phase = .arrived
        startedConfirmingAt = nil
        confirmationDeadline = nil
        if let onArrival {
            onArrival()
        } else {
            onUnscheduledArrival?(candidateFromStateCheck)
        }
    }

    private func resetToArmed() {
        dwellTask?.cancel()
        dwellTask = nil
        startedConfirmingAt = nil
        confirmationDeadline = nil
        keepTryingUntil = nil
        phase = .armed
        manager.stopUpdatingLocation()
    }

    private func fail(_ message: String) {
        dwellTask?.cancel()
        dwellTask = nil
        manager.stopUpdatingLocation()
        startedConfirmingAt = nil
        confirmationDeadline = nil
        keepTryingUntil = nil
        phase = .trouble(message)
        onTrouble?(message)
    }

    /// The dwell ran out without one good fix (indoors, basement). The phone is inside the gym
    /// area, so the trip page asks for a gym photo, while sampling carries on quietly for
    /// `ArrivalTuning.keepTrying`: a good fix that lands first confirms the arrival itself.
    private func weakSignal() {
        let message = "GymLock couldn't confirm your location."
        confirmationDeadline = nil
        keepTryingUntil = Date().addingTimeInterval(ArrivalTuning.keepTrying)
        phase = .trouble(message)
        onTrouble?(message)
    }

    /// The quiet retry is over: no more sampling. A gym photo still works.
    private func stopTrying() {
        dwellTask?.cancel()
        dwellTask = nil
        manager.stopUpdatingLocation()
        startedConfirmingAt = nil
        keepTryingUntil = nil
    }

    // MARK: - Manual confirmation

    /// Accepts arrival on the user's word after detection has genuinely failed.
    ///
    /// Only reachable from the trouble screen, and only after the automatic
    /// attempt timed out. Someone standing in their gym with locked apps must
    /// have a way out that does not depend on the weather over their GPS.
    // MARK: Manual check ("i'm at the gym")

    enum ManualCheck: Equatable {
        /// A good fix inside the gym area: the 2-minute check has started.
        case started
        /// A good fix this far from the gym: no check, the trip goes on.
        case far(CLLocationDistance)
        /// No good fix in time (weak signal, or location off): the photo check takes over.
        case noFix
    }

    /// The user taps "i'm at the gym" (Rishi, 2026-12-03: there is always a manual way in when
    /// detection fails). Asks for one fresh fix, up to `ArrivalTuning.manualFixTimeout`.
    /// Never unlocks anything by itself: it starts the normal 2-minute check, or hands over to
    /// the photo check.
    func manualCheck() async -> ManualCheck {
        guard let gym else { return .noFix }
        if case .arrived = phase { return .started }
        // Already checking (a region entry got there first): nothing new to start.
        if startedConfirmingAt != nil { return .started }

        // Plain values only: the fix is awaited off the main actor.
        let maxAccuracy = ArrivalTuning.maximumAcceptableAccuracy
        let timeout = ArrivalTuning.manualFixTimeout
        let fix: CLLocation? = await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        guard let location = update.location else { continue }
                        let fresh = abs(location.timestamp.timeIntervalSinceNow) < 30
                        if fresh, location.horizontalAccuracy >= 0, location.horizontalAccuracy <= maxAccuracy {
                            return location
                        }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        // The morning may have moved on while waiting (an arrival, the session ended).
        if case .arrived = phase { return .started }
        if startedConfirmingAt != nil { return .started }
        guard self.gym != nil, onTrouble != nil else { return .noFix }

        guard let fix else {
            // Start the check and drop straight into the weak-signal state: the trip page asks for
            // a photo, while the phone keeps listening for a good fix behind it.
            noteCandidate(manual: true)
            weakSignal()
            return .noFix
        }
        let centre = CLLocation(latitude: gym.latitude, longitude: gym.longitude)
        let distance = fix.distance(from: centre)
        guard distance <= gym.radius + ArrivalTuning.dwellTolerance else { return .far(distance) }
        noteCandidate(manual: true)
        return .started
    }

    /// A gym photo passed on the trip page, from any point in the morning (the weak-signal
    /// panel, the "can't see you yet" popup, or after the manual check).
    func acceptPhotoConfirmation() {
        if case .arrived = phase { return }
        stopTrying()
        confirmationDeadline = nil
        phase = .arrived
        onArrival?()
    }

    func acceptManualConfirmation() {
        guard case .trouble = phase else { return }
        stopTrying()
        confirmationDeadline = nil
        phase = .arrived
        onArrival?()
    }

    #if DEBUG
    /// Debug hooks. Compiled out of release entirely.
    func debugSimulateRegionEntry() { noteCandidate() }
    func debugSimulateExit(at date: Date = Date()) { handleExit(at: date) }
    func debugSimulateEntry(at date: Date = Date()) { onRegionEntry?(date) }
    func debugSimulateArrival() { confirmArrival() }
    func debugSimulateDriveBy() { noteCandidate(); resetToArmed() }
    func debugSimulateTrouble() { weakSignal() }
    /// "GPS returns" while the photo popup is up: the quiet retry gets its good fix.
    func debugSimulateSignalBack() {
        guard case .trouble = phase, keepTryingUntil != nil else { return }
        confirmArrival()
    }
    func debugSetAccuracy(_ value: Double) { lastAccuracy = value }
    #endif
}

// MARK: - CLLocationManagerDelegate

extension GymArrivalMonitor: CLLocationManagerDelegate {
    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didEnterRegion region: CLRegion
    ) {
        guard region.identifier.hasPrefix("gymlock.gym.") else { return }
        let now = Date()
        Task { @MainActor in
            // A quick trip back in after arrival: the visit carries on.
            onRegionEntry?(now)
            noteCandidate()
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didExitRegion region: CLRegion
    ) {
        guard region.identifier.hasPrefix("gymlock.gym.") else { return }
        let now = Date()
        Task { @MainActor in handleExit(at: now) }
    }

    /// Leaving before the dwell completed is the drive-by case. Leaving after
    /// arrival is reported, so the visit can tell how long they stayed.
    private func handleExit(at date: Date) {
        switch phase {
        case .confirming:
            resetToArmed()
        case .arrived:
            phase = .armed
            onRegionExit?(date)
        default:
            onRegionExit?(date)
        }
    }

    /// Answers the explicit state request used to catch someone already inside.
    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didDetermineState state: CLRegionState,
        for region: CLRegion
    ) {
        guard region.identifier.hasPrefix("gymlock.gym."), state == .inside else { return }
        Task { @MainActor in noteCandidate(fromStateCheck: true) }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard let latest = locations.last else { return }
        let accuracy = latest.horizontalAccuracy

        Task { @MainActor in
            lastAccuracy = accuracy
            // A good fix is worth evaluating immediately rather than waiting for
            // the next poll, so arrival lands as promptly as it honestly can.
            // The same while the photo popup is up and the phone is still trying.
            if case .confirming = phase { evaluateDwell() }
            if case .trouble = phase, keepTryingUntil != nil { evaluateDwell() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            refreshAvailability()
            // Re-arm on an upgrade to Always, so a user who grants background
            // access later gets background detection without re-setup.
            if canDetectArrival, let gym { arm(for: gym) }
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        monitoringDidFailFor region: CLRegion?,
        withError error: Error
    ) {
        Task { @MainActor in
            guard case .confirming = phase else { return }
            fail("GymLock couldn't watch for your gym right now.")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A single bad fix is normal indoors and is not worth surfacing. The
        // confirmation timeout is what eventually reports honest failure.
    }
}
