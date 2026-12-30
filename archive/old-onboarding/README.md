# Old onboarding (kept in case Rishi needs it)

This folder holds the first GymLock onboarding: 31 scenes on one vertical scroll.
It was the live onboarding until 2026-12-29. The new onboarding replaced it on that day.

- The files are exact copies. Nobody edits them.
- Xcode does not build this folder. It adds nothing to the app.
- Last commit where the old onboarding was live: `24e010e`.

## What is here

| Path | What it is |
|---|---|
| `Views/Onboarding/OnboardingFlowView.swift` | The order of the 31 scenes and the page turns |
| `Views/Onboarding/*Page.swift` | The story: logo, name, greeting, problem, guilt, loop, excuses, chart, caution |
| `Views/Onboarding/System/*` | The setup: commitment, Day 0, days, times, reasons, apps, alarm, summary, paywall |
| `SubscriptionStore.swift` | What the old price page used to talk to the App Store |
| `Views/Onboarding/Intro/IntroTestPages.swift` | The two chain intros, one after the other |

The shared parts it uses are still in the app: `Views/Components/*`, `Views/Onboarding/Intro/GymLockIntroView.swift` and `IntroHaptics.swift`.

## How to bring it back

```
1. Move the new files in ios-gymlock/GymLock/Views/Onboarding/ out of the app
   (keep Intro/GymLockIntroView.swift and Intro/IntroHaptics.swift)
2. Copy archive/old-onboarding/Views/Onboarding/ to ios-gymlock/GymLock/Views/Onboarding/
3. Copy SubscriptionStore.swift to ios-gymlock/GymLock/Services/
4. In System/FrequencyPages.swift, delete "extension Comparable"
   (it now lives in Utilities/ComparableClamped.swift)
5. In ContentView.swift, show OnboardingFlowView() again and force the light scheme
```

Shorter way: `git show 24e010e:ios-gymlock/GymLock/Views/Onboarding/<file>` shows any file as it was.
