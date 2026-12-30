import SwiftUI

/// Which apps get locked.
struct OBAppsPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    var body: some View {
        OBPageBody {
            OBSay(text: headline, height: 7.1)
                .obItem(0)
            OBParagraph(subline, item: 1)
                .padding(.top, m.r(1))
            picked
                .padding(.top, m.r(2))
                .obItem(2)
        }
        .onChange(of: flow.system.hasApps, initial: true) { _, hasApps in
            if hasApps { flow.ready(.apps) }
        }
    }

    private var headline: String {
        guard flow.system.hasApps else { return "Which apps should we lock?" }
        guard let count = flow.system.appCount else { return "Your apps are ready to lock." }
        return count == 1 ? "You picked 1 app to lock." : "You picked \(count) apps to lock."
    }

    private var subline: String {
        if flow.system.hasApps { return "Locked while you sleep and before the gym. Open once you’re there." }
        if flow.system[.screenTime] == .off { return "Screen Time is off. GymLock can’t lock apps without it." }
        if flow.answers.barrier == .scroll { return "You said you start scrolling. Pick those apps." }
        return "Pick the ones that keep you from the gym."
    }

    @ViewBuilder
    private var picked: some View {
        if flow.system.hasApps {
            OBPickedApps()
        } else {
            OBLockStory()
        }
    }
}

private struct OBPickedApps: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var isIn = false

    var body: some View {
        let apps = flow.system.apps
        let shown = Array(apps.prefix(5))
        VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, app in
                row(app)
                    .offset(y: isIn || calm ? 0 : m.px(26))
                    .opacity(isIn ? 1 : 0)
                    .animation(.ob(0.42, delay: 0.06 + Double(index) * 0.055, calm: calm), value: isIn)
            }
            OBSheetButton(title: apps.count > 5 ? "+ \(apps.count - 5) more. Change apps" : "Change apps", isQuiet: true) {
                Task { await flow.system.chooseApps() }
            }
            .padding(.top, m.r(0.4))
        }
        .onAppear { isIn = true }
    }

    private func row(_ app: OBChosenApp) -> some View {
        OBRow(padding: 1.1) {
            HStack(spacing: m.r(1.4)) {
                OBAppIcon(app: app, size: m.r(3.8))
                OBAppName(app: app)
                    .font(.ob(m.r(1.75), 600))
                    .tracking(-0.01 * m.r(1.75))
                    .lineLimit(1)
            }
        } trailing: {
            OBIconView(icon: .lock, size: m.r(2.2))
        }
        .foregroundStyle(tone.text)
        .accessibilityElement(children: .combine)
    }
}

/// Asleep, before the gym, there: the lock's day, told once.
private struct OBLockStory: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    /// How many rows have lit, 0 to 3.
    @State private var stage = 0
    @State private var lockScale = OBDriver(1)

    private var isLocked: Bool { stage == 1 || stage == 2 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: m.r(2.4), style: .continuous)
        VStack(spacing: 0) {
            top
            row(0, .moon, "While you sleep", sleepText, isLocked: true)
            row(1, .alarm, "Before the gym", "Until you arrive", isLocked: true)
            row(2, .pin, "At the gym", "Open until bedtime", isLocked: false)
            Text("Calls, texts, maps and alarms always work.")
                .font(.ob(m.r(1.35), 400))
                .foregroundStyle(tone.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, m.r(1.3))
                .padding(.bottom, m.r(1.4))
        }
        .padding(.top, m.r(2.2))
        .padding(.horizontal, m.r(1.8))
        .background {
            shape.fill(.white).shadow(color: .black.opacity(0.045), radius: m.r(0.6), y: m.r(0.4))
        }
        .overlay { shape.strokeBorder(tone.hairline, lineWidth: 1) }
        .task { await play() }
    }

    private var sleepText: String {
        "\(OnboardingAnswers.clock(flow.answers.bed)) to \(OnboardingAnswers.clock(flow.answers.wake))"
    }

    private var top: some View {
        HStack(spacing: m.r(1)) {
            ForEach(Array(OBStandInApp.all.prefix(3).enumerated()), id: \.element) { index, app in
                OBStandInIcon(app: app, size: m.r(5.4))
                    .scaleEffect(isLocked ? 0.92 : 1)
                    .opacity(isLocked ? 0.3 : 1)
                    .animation(.ob(0.36, isLocked ? 1 : 0.55, delay: Double(index) * 0.05, calm: calm), value: isLocked)
            }
        }
        .padding(.bottom, m.r(4.6))
        .overlay(alignment: .top) { badge.padding(.top, m.r(4.5)) }
        .frame(maxWidth: .infinity)
    }

    private var badge: some View {
        ZStack {
            Circle().fill(.white).shadow(color: .black.opacity(0.12), radius: m.r(0.5), y: m.r(0.3))
            Circle().stroke(tone.hairline, lineWidth: 1)
            OBLockView(isOpen: !isLocked, size: m.r(2.7), color: OBTone.inkColor)
                .scaleEffect(CGFloat(lockScale.value))
        }
        .frame(width: m.r(4.4), height: m.r(4.4))
    }

    private func row(_ index: Int, _ icon: OBIcon, _ title: String, _ detail: String, isLocked: Bool) -> some View {
        let isLit = index < stage
        return OBRow(icon: icon, padding: 1.1, minHeight: 6.2, isLast: index == 2) {
            VStack(alignment: .leading, spacing: m.r(0.2)) {
                Text(title)
                    .font(.ob(m.r(1.65), 600))
                    .tracking(-0.01 * m.r(1.65))
                Text(detail)
                    .font(.ob(m.r(1.35), 400))
                    .foregroundStyle(tone.secondary)
            }
        } trailing: {
            pill(isLocked)
                .scaleEffect(isLit ? 1 : 0.7)
                .opacity(isLit ? 1 : 0)
                .animation(.ob(0.36, 0.55, calm: calm), value: isLit)
        }
        .foregroundStyle(tone.text)
        .opacity(isLit ? 1 : 0.28)
        .animation(.ob(0.35), value: isLit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail), \(isLocked ? "Locked" : "Open")")
    }

    private func pill(_ isLocked: Bool) -> some View {
        Text(isLocked ? "Locked" : "Open")
            .font(.ob(m.r(1.4), 650))
            .foregroundStyle(isLocked ? .white : OBTone.inkColor)
            .lineLimit(1)
            .padding(.horizontal, m.r(1.2))
            .padding(.vertical, m.r(0.6))
            .background(isLocked ? OBTone.inkColor : .clear, in: .capsule)
            .overlay { Capsule().strokeBorder(isLocked ? .clear : OBTone.inkColor, lineWidth: m.r(0.15)) }
    }

    private func play() async {
        guard !flow.isTaught("apps") else {
            stage = 3
            return
        }
        flow.teach("apps")
        let waits: [Int] = [600, 1050, 1050]
        for index in 0..<3 {
            let wait = calm ? waits[index] * 2 / 5 : waits[index]
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, !layer.isLeaving, !flow.system.hasApps else { return }
            stage = index + 1
            if index == 0 {
                OBFeedback.lock()
            } else if index == 1 {
                if !calm { lockScale.spring(to: 1, 0.36, 0.45, velocity: 3) }
                OBFeedback.tap()
            } else {
                OBFeedback.unlock()
            }
        }
    }
}

/// A simulator has no app picker of Apple's, so this stands in for it.
struct OBStandInPicker: View {
    @Bindable var system: OBSystem

    @Environment(\.ob) private var m
    @State private var picked: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose Activities")
                .font(.ob(m.r(2.2), 700))
                .tracking(-0.02 * m.r(2.2))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, m.r(3.4))
                .padding(.bottom, m.r(1.4))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(OBStandInApp.all) { app in
                        row(app)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            OBSheetButton(title: "Done") {
                system.standIns = picked
                system.isPickingApps = false
            }
            .padding(.top, m.r(1.6))
        }
        .foregroundStyle(OBTone.inkColor)
        .padding(.horizontal, m.r(2.2))
        .padding(.bottom, m.r(1.6))
        .frame(width: m.column)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.obTone, .light)
        .preferredColorScheme(.light)
        .presentationBackground(OBTone.light.background)
        .presentationCornerRadius(m.r(3))
        .dynamicTypeSize(.large)
        .onAppear { picked = system.standIns }
    }

    private func row(_ app: OBStandInApp) -> some View {
        let isOn = picked.contains(app.name)
        return Button {
            if isOn {
                picked.remove(app.name)
            } else {
                picked.insert(app.name)
            }
            OBFeedback.select()
        } label: {
            OBRow(padding: 0.8, isLast: app.id == OBStandInApp.all.last?.id) {
                HStack(spacing: m.r(1.4)) {
                    OBStandInIcon(app: app, size: m.r(3.8))
                    Text(app.name)
                        .font(.ob(m.r(1.75), 600))
                        .tracking(-0.01 * m.r(1.75))
                }
            } trailing: {
                box(isOn)
            }
        }
        .buttonStyle(OBPressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func box(_ isOn: Bool) -> some View {
        ZStack {
            Circle().fill(isOn ? OBTone.inkColor : .clear)
            Circle().strokeBorder(isOn ? .clear : Color(white: 187 / 255), lineWidth: m.r(0.16))
            OBIconView(icon: .tick, size: m.r(1.5))
                .foregroundStyle(.white)
                .opacity(isOn ? 1 : 0)
        }
        .frame(width: m.r(2.4), height: m.r(2.4))
    }
}
