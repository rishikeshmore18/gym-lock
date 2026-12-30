import SwiftUI

/// Switching it on: what iPhone will ask, and how far we are. The button is
/// in the core.
struct OBSetupPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        OBPageBody {
            titles
                .obItem(0)
            rows
                .padding(.top, m.r(2))
                .obItem(1)
        }
        .task {
            // Refresh first: it would undo the second Screen Time question.
            await flow.system.refresh()
            guard !Task.isCancelled else { return }
            flow.system.askForScreenTimeAgain()
        }
    }

    private var isAllSet: Bool { flow.system.nextStep == nil && flow.system.areNeededOn }

    // MARK: The headline

    private var titles: some View {
        ZStack(alignment: .topLeading) {
            title("You’re in. Let’s switch it on.", "iPhone will ask about each one. Here’s what it’s for.")
                .opacity(isAllSet ? 0 : 1)
                .offset(y: isAllSet && !calm ? m.px(-22) : 0)
                .animation(.ob(0.3, calm: calm), value: isAllSet)
                .accessibilityHidden(isAllSet)
            title("Your next gym day is set.", "\(flow.answers.nextDayName()), \(OnboardingAnswers.clock(flow.answers.gym))")
                .opacity(isAllSet ? 1 : 0)
                .offset(y: isAllSet || calm ? 0 : m.px(22))
                .animation(.ob(0.45, delay: 0.09, calm: calm), value: isAllSet)
                .accessibilityHidden(!isAllSet)
        }
        .frame(maxWidth: .infinity, minHeight: m.r(12.4), maxHeight: m.r(12.4), alignment: .topLeading)
    }

    private func title(_ head: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: m.r(1.1)) {
            OBHeadline(head, item: nil)
                .fixedSize(horizontal: false, vertical: true)
            OBParagraph(text, item: nil)
        }
    }

    // MARK: The questions

    private var rows: some View {
        let steps = flow.system.steps
        return VStack(spacing: 0) {
            ForEach(steps) { step in
                row(step, isLast: step == steps.last)
            }
        }
    }

    private func row(_ step: OBSystem.Step, isLast: Bool) -> some View {
        let next = flow.system.nextStep
        let isBright = next == nil || next == step || flow.system[step] == .on
        return OBRow(icon: icon(step), padding: 1.4, isLast: isLast) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name(step))
                    .font(.ob(m.r(1.75), 600))
                    .tracking(-0.01 * m.r(1.75))
                    .foregroundStyle(tone.text)
                Text(detail(step))
                    .font(.ob(m.r(1.4), 500))
                    .foregroundStyle(tone.secondary)
                    .opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } trailing: {
            state(step)
        }
        .foregroundStyle(tone.text)
        .opacity(isBright ? 1 : 0.5)
        .animation(.ob(0.3), value: isBright)
        .accessibilityElement(children: .combine)
        .accessibilityValue(flow.system[step] == .on ? "On" : "")
    }

    private func stateText(_ step: OBSystem.Step) -> String {
        switch flow.system[step] {
        case .on: "On"
        case .off: "Off"
        case .partly: "While using"
        case .unasked: step.isNeeded ? "" : "Optional"
        }
    }

    private func state(_ step: OBSystem.Step) -> some View {
        let text = stateText(step)
        let isOn = flow.system[step] == .on
        return ZStack(alignment: .trailing) {
            Group {
                if isOn {
                    OBIconView(icon: .tick, size: m.r(2.2))
                } else {
                    Text(text)
                        .font(.ob(m.r(1.4), 500))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(tone.secondary)
            .id(text)
            .transition(calm ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
        }
        .animation(.ob(0.34, 0.65, calm: calm), value: text)
    }

    private func icon(_ step: OBSystem.Step) -> OBIcon {
        switch step {
        case .screenTime: .phone
        case .alarms: .alarm
        case .location: .pin
        case .reminders: .note
        case .health: .hand
        }
    }

    private func name(_ step: OBSystem.Step) -> String {
        switch step {
        case .screenTime: "Screen Time"
        case .alarms: "Alarms"
        case .location: "Location"
        case .reminders: "Reminders"
        case .health: "Apple Health"
        }
    }

    private func detail(_ step: OBSystem.Step) -> String {
        switch step {
        case .screenTime: "Pauses the apps you chose"
        case .alarms: flow.system.ringsOnSilent ? "Ring even on silent" : "Ring when it’s time to go"
        case .location: "Unlocks apps when you arrive"
        case .reminders: "Your week and your streak"
        case .health: "Counts workouts for you"
        }
    }
}
