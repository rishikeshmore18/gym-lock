//
//  GymLockApp.swift
//  GymLock
//
//  Created by Rork on August 17, 2026.
//

import SwiftUI
import UIKit
import UserNotifications

@main
struct GymLockApp: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientation
    /// First stored property, so the launch diagnostics are armed before any store is created.
    private let sentinel: Void = CrashSentinel.install()
    @State private var launchReport: String? = CrashSentinel.previousReport
    @State private var store = AppStore()
    /// Owns the morning state machine for the lifetime of the app, so a session
    /// survives the user moving between screens.
    @State private var coordinator = GymSessionCoordinator()
    @State private var alarmPlayer = AlarmSoundPlayer()
    /// One photo store for the whole app: the Progress tab shows it, and the
    /// gym flow listens for camera photos that prove a workout.
    @State private var photos = ProgressPhotoStore()

    /// Held for the lifetime of the app: `UNUserNotificationCenter` keeps only
    /// a weak reference to its delegate.
    private let notificationDelegate = AlarmNotificationDelegate()

    @Environment(\.scenePhase) private var scenePhase

    init() {
        HeroTrace.log("app.launch")
        // Both of these must happen before the system can deliver a launch
        // notification. Doing it in `.task` is too late for a cold launch from
        // an alarm tap: the response is dropped and the morning never starts.
        UNUserNotificationCenter.current().delegate = notificationDelegate
        AlarmNotificationDelegate.registerCategories()

        // Starts the launch cover's clock with the process rather than with
        // the first frame. It does no work of its own.
        _ = LaunchCover.shared
    }

    var body: some Scene {
        WindowGroup {
            if let report = launchReport {
                LaunchReportView(report: report) { safe in
                    CrashSentinel.heroSafeMode = safe
                    CrashSentinel.clearPrevious()
                    launchReport = nil
                }
            } else {
                app
            }
        }
    }

    private var membership: MembershipStore { .shared }

    private var app: some View {
            ContentView()
                .environment(store)
                .environment(coordinator)
                .environment(alarmPlayer)
                .environment(photos)
                .task {
                    coordinator.attach(photos: photos)
                    // What was known last time decides before anything can
                    // ring or lock; the App Store's answer follows.
                    coordinator.setMembership(isOpen: membership.isOpen)
                    coordinator.attach(to: store)
                    membership.start()
                    guard !coordinator.isSettingUp else { return }
                    await coordinator.syncAlarms()
                }
                .onChange(of: membership.isOpen) { _, isOpen in
                    coordinator.setMembership(isOpen: isOpen)
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    // A plan that ended while the app was away.
                    Task { await membership.refreshEntitlement() }

                    // Everything that has to recover from time passing while the
                    // app was not running happens here: the shield failsafe, the
                    // shield/session reconciliation, and any workout Health wrote
                    // in the meantime.
                    coordinator.applicationDidBecomeActive()

                    // Re-syncing alarms on every foreground keeps the OS in step
                    // after a timezone change, a reinstall, or an edit made while
                    // suspended. `replaceAll` is idempotent, so this converges
                    // rather than accumulating duplicates.
                    guard !coordinator.isSettingUp else { return }
                    Task { await coordinator.syncAlarms() }
                }
    }
}
