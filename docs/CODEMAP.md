# GymLock Codemap (read this first, ~1.5k tokens)
Repo: rishikeshmore18/gym-lock. All Swift is under `ios-gymlock/GymLock/` (408 files, ~119k lines). Paths below are relative to that folder unless they start with `docs/` or a target name.
Docs: `docs/FLOW.md` (behaviour rules), `docs/UI-RULES.md` (design rules), `CLAUDE.md`, `rork.json`, `docs/hero-pack/` (Matrix/Ridge hero reference), `docs/intro-reference/` (intro images).
Last mapped commit: fe74049 + home-workout-photo-step branch (2026-12-06).

## How to find anything (cheapest order)
1. Find the feature in the table below, then open only the named file(s).
2. Not listed? `grep -i "word" docs/CODEMAP-FILES.md` (one line per file: lines, types, purpose).
3. Need a symbol inside a file? `grep -n "name" <file>` then read that range with offset/limit. Never read big files whole (biggest: GymSessionCoordinator 2425 lines, WakeIntroView 2268, DayDial 1740, GymSessionCoordinator+Debug 1584, AlarmSettingsView 1322, SongTrimmerView 1118).
4. If a change adds, renames or deletes files, run the regenerate command at the top of CODEMAP-FILES.md and update the table here.

## Feature → where it lives
| Feature | Files |
|---|---|
| App entry, routing | GymLockApp, ContentView (routes onboarding / morning setup / home) |
| Onboarding story (31 scenes) | Views/Onboarding/OnboardingFlowView + *Page files; Views/Onboarding/System/* (setup pages); Views/Onboarding/Intro/*; Models/OnboardingProfile |
| Home tab (today card, calendar strip, streak) | Views/Home/TodayHomeView, CalendarStripView, StreakChip/StreakCard/StreakIntroController; Views/HomeView (older home) |
| Tab bar and shell | Views/Home/RootTabView, RootTabBar (Liquid Glass bar), GlassSurface |
| Hero card (Matrix / Ridge art) | Views/Home/Hero/DynamicHeroCard; Hero/Matrix/* (engine, board, 20 scenes MX*.swift in Matrix/Scenes); Hero/Ridge/* (canvas, runtime, Gen/RW*); card style chosen in Views/Home/PreferencesView; copy Models/HeroCopy; state Models/HeroMomentResolver (incl. skip / reschedule card words), HeroMoment, HomeStage; skip / reschedule / verified arrival fold into the card = Views/Home/Hero/HomeLanding (prototype docs/prototypes/skip-to-home.html); streak-at-risk warning card + its two buttons = Views/Home/Hero/Risk/* (StreakRiskCard host, RiskPeakArt + RiskToneArt = the peak in Ridge + Matrix, RiskHorizonArt = the horizon in both, RiskScene = the random pick), rule Models/StreakRisk, when it replaces the card HeroMomentResolver.riskOnHome (prototype docs/prototypes/streak-risk-card.html) |
| "Done" celebration flow | Views/Home/Hero/DoneFlow/*; ViewModels/CelebrationQueue |
| Progress tab (stats, period card, charts) | Views/Progress/ProgressTabView, ProgressPeriodCard, ProgressChartKit, ProgressStatCard; Models/ProgressPeriod; ViewModels/ProgressPeriodModel |
| Progress photos | Views/Progress/ProgressPhoto* files; Services/ProgressPhotoStore, ProgressPhotoCameraModel; Models/ProgressPhoto, PendingProgressPhoto |
| Hall of Fame (film reel) | Views/Progress/HallOfFame/* (HallOfFameView, FilmStripView, ReelCanvas, ReelScene, HallOfFameModel) |
| Badges | Views/Progress/Badges/*; Models/Badges/BadgeEngine; ViewModels/BadgeStore |
| Share / story editor | Views/Share/*; Views/Share/Frames/*; Models/Share/*; Services/Share/*; ViewModels/StoryEditorModel |
| Community, Profile, Preferences | Views/Home/CommunityView, ProfileView, PreferencesView |
| Alarm settings and rules | Views/Morning/AlarmSettingsView, AlarmSlotEditor, AlarmSound*, AlarmScreenPickerView, AlarmHapticsListView, DayDial, RhythmDial; Models/AlarmRules, AlarmScreenStyle, AlarmHaptic |
| Alarm scheduling / ringing | Services/AlarmKitAlarmScheduler, NotificationAlarmScheduler, AlarmScheduling, AlarmRinger, AlarmSoundPlayer, AlarmIntents, AlarmHandoff, MorningNotifier; ring screen Views/Morning/AlarmFiredView |
| Wake-up intro screen | Views/Morning/WakeIntro/Core (WakeIntroView, WakeStage); Matrix/ and Ridge/ variants; Integration/WakeIntroPresenter |
| Morning plan and schedule | Models/MorningPlan, GymSchedule; Views/Morning/MorningAlarmPlanView, SleepWakeRhythmView, MorningSetupFlowView, MorningFlowView, MorningKit |
| Session state machine (the brain) | Services/GymSessionCoordinator (+Debug); Models/GymSession, SessionResume, SessionEvent, SkipRules, SessionVoice |
| Missions (wake-up tasks) | Views/Morning/ActivationMissionView, MissionRunnerView; Views/Morning/Missions/* ; Models/ActivationMission; Services/MissionVerification, VisionMissionVerifier, SpeechMissionVerifier, MotionMissionMonitor, MissionCameraModel |
| Trip page (countdown, leaving home, live map, arrival check) | Views/Morning/Trip/* (TripView host, TripModel route+GPS, RidgeTripView, MatrixTripView, TripConfetti, TripSimulation debug, GymPhotoCameraView = weak-GPS gym photo fallback, TripPopup = settings / "can't see you yet" sheets, "i'm at the gym" in TripStatusRow; Services/GymPhotoReference = gym photo fingerprints; prototypes docs/prototypes/gps-fallback.html, gps-cases.html); routed from Views/Morning/MorningFlowView |
| Gym location, arrival, departure | Models/GymLocation; Services/GymArrivalMonitor, SessionLocationMonitor, GymVisitTracker, GymSearchService; Views/Morning/GymPickerView (setup, Profile > Gym location, and in place of the trip page when no gym is saved); Models/GymVisit |
| Screen Time lock (Family Controls) | Services/FamilyControlsShieldService, AppShielding, DemoShieldService; Views/Morning/BlockedAppsSetupView; targets GymLockShieldAction, GymLockShieldConfig, GymLockNightMonitor; shared code `ScreenTimeShared/` |
| "Plans changed" pause (30 s wait, then straight to the can't today screen; Ridge / Matrix printer by card style, Day 0 at the worst moment) | Views/Morning/PlansChangedView (host: clock, chrome, buttons); Views/Morning/PlansChanged/* (PauseFacts real data, PauseScript copy and timing, PauseHaptics, RidgePauseStage, MatrixPrinterPauseStage, Day0PauseStage); prototype docs/prototypes/plans-changed-pause.html |
| Workout proof, "can't today" | Services/HealthWorkoutObserver, WorkoutVerification; home workout photo step (after "finish": 15 s Health check in the finish button, then the photo, 10-min window, on-device person check, counted lands on Home + done flow) = Views/Morning/HomeWorkout/PhotoStep/* (HomeWorkoutPhotoView host + camera, PhotoStepModel contract/timing/copy, RidgeFirstLightPhotoStage, MatrixSwarmPhotoStage), Services/PersonInPhotoCheck; prototype docs/prototypes/home-workout-photo-step.html; home workout (setup + count-up timer, 20 min minimum) = Views/Morning/HomeWorkout/* (HomeWorkoutView host + chrome + haptics, HomeWorkoutModel contract/clock/copy, HomeWorkoutRidge geometry, looks RidgeAscentLook, RidgeSunriseLook, MatrixSwarmLook, MatrixStackLook; prototype docs/prototypes/home-workout-variations.html); "can't today" screen = Views/Morning/CantTodayView (host, picks look like the pause) + Views/Morning/CantToday/* (CantTodayModel data, shared Drum/Hold/Nudger, MatrixPrinterCantTodayB, RidgeCantTodayB, Day0CantTodayB); prototype docs/prototypes/cant-today-variations.html |
| Momentum and freezes | Models/MomentumLog, MomentumField, FreezeCalendar; Views/Home/Visuals/Momentum* |
| App-wide state, subscription | ViewModels/AppStore, LaunchCover; Services/SubscriptionStore, CrashSentinel; Models/NotificationRoute |
| Design tokens, haptics | Utilities/Theme, Haptics; reusable UI in Views/Components/* (GlassCircleButton, HoldToCommitButton, ValueWheel, VerticalPager, ...) |
| Debug-only screens | Views/Morning/DebugSimulator/*, DebugMorningPanel, Home/Hero/HeroCardLabView (skip in design work) |
| Tests | GymLockTests (39 files, named after what they test), GymLockUITests |

## Rules of thumb
- Models are plain data and rules; Services touch the system (alarms, location, Screen Time); Views draw; ViewModels hold app state.
- Matrix and Ridge each have a parity twin (`MatrixParity*`) used to check Swift against the web reference.
- Light mode only. Liquid Glass only on floating controls (see docs/UI-RULES.md).
