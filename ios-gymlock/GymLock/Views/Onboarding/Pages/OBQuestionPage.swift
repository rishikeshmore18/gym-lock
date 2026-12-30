import SwiftUI

/// The four questions that are answered with one tap.
struct OBQuestionPage: View {
    let page: OBPage

    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Set by the first tap. No other tap counts after it.
    @State private var chosen: String?
    @State private var labels: [String: CGRect] = [:]

    var body: some View {
        OBPageBody {
            // Up to 7 units of air over the question, less on a full page.
            Color.clear.frame(minHeight: 0, maxHeight: m.r(7))
            OBEcho(text: echo)
                .obAnchor(.hang)
            OBHeadline(question, item: 0)
            VStack(spacing: m.r(0.9)) {
                ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                    option(choice)
                        .obItem(index + 1)
                }
            }
            .padding(.top, m.r(2.6))
        }
        .task(id: chosen) { await moveOn() }
    }

    // MARK: What is asked

    private var echo: String {
        let answers = flow.answers
        switch page {
        case .life: return "Nice to meet you, \(answers.name)."
        case .pattern: return answers.life?.title ?? ""
        case .barrier:
            return answers.pattern == .begin
                ? OnboardingAnswers.Pattern.begin.title
                : "\(answers.missedDays * 52) days to take back"
        default: return answers.barrierText
        }
    }

    private var question: String {
        switch page {
        case .life: "What best describes your days?"
        case .pattern: "How has the gym been going lately?"
        case .barrier:
            flow.answers.pattern == .begin ? "What could get in the way?" : "When you miss the gym, what happens?"
        default: "\(flow.answers.name), why does the gym matter to you?"
        }
    }

    private var choices: [OBQuestionChoice] {
        switch page {
        case .life:
            return OnboardingAnswers.Life.allCases.map { OBQuestionChoice(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        case .pattern:
            return OnboardingAnswers.Pattern.allCases.map { OBQuestionChoice(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        case .barrier:
            let life = flow.answers.life
            return OnboardingAnswers.Barrier.allCases.map {
                OBQuestionChoice(id: $0.rawValue, title: $0.title(life: life), icon: $0.icon)
            }
        default:
            return OnboardingAnswers.Why.allCases.map { OBQuestionChoice(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        }
    }

    private var answer: String? {
        switch page {
        case .life: flow.answers.life?.rawValue
        case .pattern: flow.answers.pattern?.rawValue
        case .barrier: flow.answers.barrier?.rawValue
        default: flow.answers.why?.rawValue
        }
    }

    // MARK: One answer

    private func option(_ choice: OBQuestionChoice) -> some View {
        let isChosen = (chosen ?? answer) == choice.id
        let size = m.r(1.7)
        return Button {
            pick(choice.id)
        } label: {
            HStack(spacing: m.r(1.4)) {
                icon(choice)
                Text(choice.title)
                    .font(.ob(size, 500))
                    .tracking(-0.01 * size)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OBStageSpace.name)) } action: { frame in
                        labels[choice.id] = frame
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                OBIconView(icon: .tick, size: m.r(2.2))
                    .opacity(isChosen ? 0.85 : 0)
                    .scaleEffect(isChosen ? 1 : 0.7)
            }
            .foregroundStyle(isChosen ? tone.onText : tone.text)
            .padding(.horizontal, m.r(1.7))
            .frame(maxWidth: .infinity, minHeight: m.r(6))
            .background(isChosen ? tone.on : tone.fill, in: .rect(cornerRadius: m.r(1.6), style: .continuous))
            .contentShape(.rect)
            .animation(.easeOut(duration: 0.16), value: isChosen)
        }
        .buttonStyle(OBPressStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func icon(_ choice: OBQuestionChoice) -> some View {
        let isPicked = chosen == choice.id && !calm
        return OBIconView(icon: choice.icon, size: m.r(2.2))
            .opacity(0.85)
            .keyframeAnimator(initialValue: CGFloat(1), trigger: isPicked) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                CubicKeyframe(CGFloat(1.15), duration: 0.07)
                SpringKeyframe(CGFloat(1), duration: 0.34, spring: Spring(response: 0.34, dampingRatio: 0.45))
            }
    }

    // MARK: Choosing

    private func pick(_ key: String) {
        guard chosen == nil, !layer.isLeaving else { return }
        chosen = key
        OBFeedback.select()
        switch page {
        case .life: flow.answers.life = OnboardingAnswers.Life(rawValue: key)
        case .pattern: flow.answers.pattern = OnboardingAnswers.Pattern(rawValue: key)
        case .barrier: flow.answers.barrier = OnboardingAnswers.Barrier(rawValue: key)
        default:
            let why = OnboardingAnswers.Why(rawValue: key)
            // Another motive: the sentence written for the old one goes.
            if flow.answers.why != why { flow.answers.reason = "" }
            flow.answers.why = why
        }
    }

    private var next: OBPage {
        switch page {
        case .life: .pattern
        case .pattern: flow.answers.pattern == .begin ? .barrier : .miss
        case .barrier: .why
        default: .deeper
        }
    }

    /// A moment to see the choice, then the words fly to the next page.
    private func moveOn() async {
        guard let key = chosen else { return }
        try? await Task.sleep(for: .milliseconds(calm ? 120 : 230))
        guard !Task.isCancelled, !layer.isLeaving, flow.page == page else { return }
        var flyer: OBFlyer?
        if let frame = labels[key], let choice = choices.first(where: { $0.id == key }) {
            let fromSize = m.r(1.7)
            let toSize = m.r(1.6)
            let height = m.r(2.2) * fromSize / toSize
            flyer = OBFlyer(
                text: choice.title,
                from: CGRect(x: frame.minX, y: frame.midY - height / 2, width: frame.width, height: height),
                fromSize: fromSize,
                toSize: toSize,
                weight: 400,
                target: .echo,
                opacity: 0.5
            )
        }
        flow.go(next, flying: flyer)
    }
}

nonisolated private struct OBQuestionChoice: Identifiable {
    let id: String
    let title: String
    let icon: OBIcon
}
