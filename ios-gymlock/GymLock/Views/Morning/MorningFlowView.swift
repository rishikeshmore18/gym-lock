import SwiftUI

/// The router for a live morning.
///
/// Every screen shown here is chosen from `GymSessionCoordinator.route`, which
/// is itself derived from the single session state. There is no navigation stack
/// and no local "which screen am I on" flag, because either would be a second
/// source of truth able to disagree with the session — and disagreeing with the
/// session is exactly how a flow like this ends up showing a countdown that has
/// already expired.
struct MorningFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(GymSessionCoordinator.self) private var coordinator

    /// Raised by the two success screens. The morning flow is itself a
    /// full-screen cover, so the editor is presented from here rather than
    /// from the tab shell underneath it, which is not on screen.
    @State private var shareOrigin: ShareOrigin?

    /// The session whose trip page is on screen right now. Arrival only plays
    /// the trip's "verified" finale when the user was looking at the trip.
    @State private var tripShownFor: UUID?
    /// The session whose X on the trip page opened the 30-second pause (first time this morning).
    @State private var tripPauseFor: UUID?

    private var session: GymSession? { coordinator.session }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            if let session, let route = coordinator.route {
                screen(for: route, session: session)
                    .transition(.opacity)
                    // The trip is one page across its routes, so it keeps one
                    // identity and changes in place instead of being rebuilt.
                    .id(screenKey(for: route, session: session))
            }
        }
        .animation(Theme.settle, value: coordinator.route)
        .storyEditor(origin: $shareOrigin)
        // Location allowed for the first time mid-trip: start watching for the arrival now.
        .onChange(of: coordinator.arrival.canDetectArrival) { _, canDetect in
            if canDetect { coordinator.watchForGymMidSession() }
        }
        // The X on the trip page: the 30-second pause the first time this morning, then can't today.
        .fullScreenCover(isPresented: tripPauseBinding) {
            if let session {
                PlansChangedView(
                    session: session,
                    context: .windowOpen,
                    onStillGoing: { tripPauseFor = nil },
                    onQuickWorkout: {
                        tripPauseFor = nil
                        coordinator.offerQuickWorkout()
                    },
                    onCantToday: {
                        tripPauseFor = nil
                        coordinator.beginCantToday(from: .trip)
                    }
                )
            }
        }
    }

    /// Skip, reschedule and a verified arrival end the morning on Home: the screen is captured
    /// first, the cover goes without its slide, and `HomeLandingHost` folds the captured frame
    /// into the hero card.
    private func landOnHome(_ end: () -> Void) {
        HomeLanding.shared.capture()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { end() }
        // Nothing ended (a time that was no longer free): no landing.
        if coordinator.isSessionLive { HomeLanding.shared.finish() }
    }

    private var tripPauseBinding: Binding<Bool> {
        Binding(
            get: { tripPauseFor != nil && tripPauseFor == session?.id },
            set: { if !$0 { tripPauseFor = nil } }
        )
    }

    /// The X on the trip page, or "End" on the gym picker. The 30-second pause plays once a morning: if it has
    /// already been seen, the X goes straight to the can't today screen.
    private func endFromTrip(_ session: GymSession) {
        if PauseSeenLedger.hasSeen(session.id) {
            coordinator.beginCantToday(from: .trip)
        } else {
            tripPauseFor = session.id
        }
    }

    // MARK: - Routing

    /// Countdown, departure and the arrival check are one trip page. It needs a gym to draw
    /// a route to; without one, `needsGym` asks for it first.
    private func usesTrip(_ route: MorningRoute, session: GymSession) -> Bool {
        guard store.primaryGym != nil else { return false }
        switch route {
        // A weak signal at the gym stays on the trip page, which asks for a gym photo.
        case .countdown, .departed, .confirmingArrival, .arrivalTrouble:
            return true
        case .gymSuccess:
            return tripShownFor == session.id
        default:
            return false
        }
    }

    /// On the way with no gym saved (skipped in setup). The gym picker takes the trip page's
    /// place, and the trip page opens as soon as a gym is picked.
    private func needsGym(_ route: MorningRoute) -> Bool {
        guard store.primaryGym == nil else { return false }
        switch route {
        case .countdown, .departed, .confirmingArrival, .arrivalTrouble: return true
        default: return false
        }
    }

    private func screenKey(for route: MorningRoute, session: GymSession) -> String {
        if usesTrip(route, session: session) { return "trip" }
        // One identity across its routes: leaving home mid-search keeps the typed name.
        if needsGym(route) { return "addGym" }
        // Setup, the running timer and the Health check are one page: the art morphs in place.
        // The photo step is its own page. A counted workout stays on whichever page was up.
        if let home = homeWorkoutScreen(for: route, session: session) { return home.rawValue }
        return String(describing: route)
    }

    @ViewBuilder
    private func screen(for route: MorningRoute, session: GymSession) -> some View {
        if usesTrip(route, session: session), let gym = store.primaryGym {
            tripScreen(route: route, session: session, gym: gym)
        } else if needsGym(route) {
            addGymScreen(session: session)
        } else if let home = homeWorkoutScreen(for: route, session: session) {
            homeWorkoutView(home, route: route, session: session)
        } else {
            routedScreen(for: route, session: session)
        }
    }

    // MARK: - Home workout (FLOW, Flow 4)

    private enum HomeWorkoutScreen: String {
        /// Setup, timer and the Health check after "finish".
        case workout = "homeWorkout"
        /// The photo step.
        case photo = "homeWorkoutPhoto"
    }

    private func homeWorkoutScreen(for route: MorningRoute, session: GymSession) -> HomeWorkoutScreen? {
        switch route {
        case .quickWorkoutPicker, .quickWorkoutActive, .homeWorkoutCheck:
            return .workout
        case .homeWorkoutProof:
            return .photo
        case .homeWorkoutCounted:
            // Counted during the Health check: the workout page plays the beat. After the photo
            // step opened: the photo step plays it.
            return session.photoStepStartedAt == nil ? .workout : .photo
        default:
            return nil
        }
    }

    /// One branch per page, so a route change inside the page (start, finish, counted) keeps the
    /// view and its state instead of rebuilding it.
    @ViewBuilder
    private func homeWorkoutView(_ screen: HomeWorkoutScreen, route: MorningRoute, session: GymSession) -> some View {
        let sessionID = session.id
        let counted = {
            guard coordinator.session?.id == sessionID else { return }
            landOnHome { coordinator.endHomeWorkoutOnHome() }
        }
        switch screen {
        case .workout:
            HomeWorkoutView(
                session: session,
                isRunning: route != .quickWorkoutPicker,
                isAtCap: coordinator.homeWorkoutCapReached,
                onStart: { coordinator.startQuickWorkout(minutes: HomeWorkoutRules.defaultMinutes) },
                onReachedMinimum: { coordinator.quickWorkoutReachedMinimum() },
                onFinish: { coordinator.finishQuickWorkout(completed: $0) },
                onClose: { coordinator.leaveQuickWorkoutPicker() },
                onBack: { coordinator.backOutOfQuickWorkout() },
                onCounted: counted
            )
        case .photo:
            HomeWorkoutPhotoView(
                session: session,
                onCounted: counted,
                onUncounted: {
                    guard coordinator.session?.id == sessionID else { return }
                    coordinator.endHomeWorkoutUncounted()
                }
            )
        }
    }

    private func addGymScreen(session: GymSession) -> some View {
        GymPickerView(
            onPicked: { gym in
                withAnimation(Theme.settle) { store.primaryGym = gym }
                coordinator.watchForGymMidSession()
                coordinator.arrival.requestAlways()
            },
            onSkip: { endFromTrip(session) },
            skipTitle: "End"
        )
        // The "I'm up" wake page when missions are off, as on the trip page.
        .overlay {
            WakeIntroPresenter(session: session, route: .countdown)
        }
    }

    private func tripScreen(route: MorningRoute, session: GymSession, gym: GymLocation) -> some View {
        let sessionID = session.id
        return TripView(
            session: session,
            route: route,
            gym: gym,
            onLeft: { coordinator.markDeparted(detected: false) },
            onEnd: { endFromTrip(session) },
            onPhotoVerified: { data in coordinator.confirmArrivalByPhoto(imageData: data) },
            onAcknowledgeDeparture: { coordinator.acknowledgeDeparture() },
            onShown: { tripShownFor = sessionID },
            onHidden: { if tripShownFor == sessionID { tripShownFor = nil } },
            // No arrival screen (Rishi, 2026-11-30): after "verified" the trip folds into the
            // Home hero card, which shows the apps unlocked and the gym timer. The celebration
            // stays in the done flow once the workout counts.
            onFinaleDone: {
                guard coordinator.session?.id == sessionID else { return }
                landOnHome { coordinator.endArrivalOnHome() }
            },
            onManualCheck: { await coordinator.manualCheckIn() },
            photoCheck: { coordinator.gymPhotoCheck }
        )
    }

    @ViewBuilder
    private func routedScreen(for route: MorningRoute, session: GymSession) -> some View {
        switch route {
        case .decision:
            AlarmFiredView(
                session: session,
                onGoing: { coordinator.commitToGoing() },
                onSnooze: { coordinator.snooze() },
                runningLateOptions: coordinator.runningLateOptions,
                onRunningLate: { coordinator.runningLate(by: $0) },
                onCantToday: { coordinator.beginCantToday(from: .alarm) }
            )

        case .mission:
            ActivationMissionView(
                session: session,
                onComplete: { coordinator.completeMission() },
                onChoose: { coordinator.chooseMission($0) },
                onReroll: { coordinator.rerollMission(capabilities: $0) },
                onSkip: { coordinator.skipMission() },
                onCancel: { coordinator.beginCantToday(from: .trip) }
            )

        case .countdown, .departed, .confirmingArrival, .arrivalTrouble:
            // The trip page, or the gym picker without a gym. Drawn in screen(for:session:) above.
            EmptyView()

        case .plansChanged:
            PlansChangedView(
                session: session,
                context: .windowClosed,
                onStillGoing: { coordinator.grantGrace() },
                onQuickWorkout: { coordinator.offerQuickWorkout() },
                onCantToday: { coordinator.beginCantToday(from: .closedWindow) }
            )

        case .quickWorkoutPicker, .quickWorkoutActive, .homeWorkoutCheck, .homeWorkoutProof, .homeWorkoutCounted:
            // Drawn by homeWorkoutView(_:route:session:) above.
            EmptyView()

        case .cantToday:
            CantTodayView(
                session: session,
                plan: coordinator.skipScreen,
                choices: coordinator.rescheduleChoices,
                defaultTimeFor: { coordinator.rescheduleDefaultTime(for: $0) },
                isTimeAvailable: { coordinator.isRescheduleTimeAvailable($1, on: $0) },
                isComebackModeOn: store.profile.comebackModeEnabled,
                onReschedule: { day, time in
                    landOnHome { coordinator.reschedule(to: day, at: time) }
                },
                onHomeWorkout: { coordinator.resolveCantToday(.homeWorkout) },
                onSkip: { landOnHome { coordinator.resolveCantToday(.skip) } },
                onBack: {
                    // Back to "let's go" when they came from the wake page's "plans changed".
                    if coordinator.cantTodayOrigin == .wakePage { WakeIntroLedger.allowReplay(session.id) }
                    coordinator.leaveCantToday()
                },
                startsOnPicker: coordinator.wantsReschedulePicker,
                onPickerShown: { coordinator.consumeReschedulePicker() }
            )

        case .gymSuccess:
            // Arrival without the trip page on screen ("I'm here" after trouble, a restored
            // session, no gym route). There is no arrival screen: the screen that was up folds
            // into the Home hero card.
            Theme.canvas
                .ignoresSafeArea()
                .onAppear {
                    // Next main-actor turn: never end the session inside a view update.
                    let id = session.id
                    Task { @MainActor in
                        guard coordinator.session?.id == id, coordinator.route == .gymSuccess else { return }
                        landOnHome { coordinator.endArrivalOnHome() }
                    }
                }
        }
    }
}


