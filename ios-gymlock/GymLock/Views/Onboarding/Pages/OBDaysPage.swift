import SwiftUI

/// The gym first, then the days.
struct OBDaysPage: View {
    @Environment(OBFlow.self) private var flow
    @Environment(OBLayer.self) private var layer
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm

    /// 1 is the big card, 0 a slim row.
    @State private var card = OBDriver(1)
    @State private var pinY = OBDriver(0)
    @State private var ripple = OBDriver(1)
    @State private var countScale = OBDriver(1)
    @State private var rowScales: [OBDriver] = (0..<7).map { _ in OBDriver(1) }
    @State private var isListShown = false
    @State private var areRowsIn = false
    @State private var labelOpacity: Double = 1

    var body: some View {
        OBPageBody {
            OBSay(text: headline, style: OBTextStyle(size: 3.4), height: 7.4)
                .obItem(0)
            gymCard
                .padding(.top, m.r(1.6))
                .obItem(0)
            dayList
                .padding(.top, m.r(1.8))
                .opacity(isListShown ? 1 : 0)
                .allowsHitTesting(isListShown)
                .accessibilityHidden(!isListShown)
        }
        .onAppear { arrive() }
        .onChange(of: flow.isGymAnswered) { _, isAnswered in answered(isAnswered) }
        .onChange(of: flow.signal) { _, signal in
            guard signal?.kind == .useThreeDays, !layer.isLeaving else { return }
            Task { await useThreeDays() }
        }
        .task { await showPin() }
        .task(id: flow.isGymAnswered) { await showDays() }
    }

    private var headline: String {
        flow.isGymAnswered ? "Which days will you go to the gym?" : "First, where do you train?"
    }

    private func arrive() {
        let isAnswered = flow.isGymAnswered
        card.isCalm = calm
        card.set(isAnswered ? 0 : 1)
        isListShown = isAnswered
        areRowsIn = isAnswered
    }

    private func answered(_ isAnswered: Bool) {
        guard isAnswered, !isListShown, !layer.isLeaving else { return }
        OBFeedback.soft()
        card.spring(to: 0, 0.5, 0.9)
        isListShown = true
        areRowsIn = true
    }

    // MARK: The gym card

    private var gymName: String {
        flow.system.gym?.name ?? (flow.isGymAnswered ? "Add it later" : "Find your gym")
    }

    private var gymCard: some View {
        let p = CGFloat(card.value)
        let height = m.r(6.2) + (m.r(17.4) - m.r(6.2)) * p
        let shape = RoundedRectangle(cornerRadius: m.r(2), style: .continuous)
        return Button {
            flow.isSheetOpen = true
        } label: {
            ZStack(alignment: .top) {
                Color.white
                map
                    .frame(height: m.r(11))
                    .background(Color(red: 244 / 255, green: 242 / 255, blue: 236 / 255))
                    .opacity(Double(min(max(p * 1.6 - 0.6, 0), 1)))
            }
            .frame(height: height, alignment: .top)
            // On top of the map, on the floor of the card, at any height.
            .overlay(alignment: .bottom) { gymRow }
            .frame(maxWidth: .infinity)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color(red: 228 / 255, green: 226 / 255, blue: 220 / 255), lineWidth: 1) }
            .background {
                shape.fill(.white).shadow(color: .black.opacity(0.05), radius: m.r(1.2), y: m.r(0.8))
            }
            .contentShape(.rect)
        }
        .buttonStyle(OBPressStyle())
        .accessibilityLabel("Your gym, \(gymName)")
    }

    private var gymRow: some View {
        HStack(spacing: m.r(1.3)) {
            OBIconView(icon: .pin, size: m.r(2.4))
            VStack(alignment: .leading, spacing: m.r(0.15)) {
                Text("Your gym")
                    .font(.ob(m.r(1.35), 400))
                    .foregroundStyle(tone.secondary)
                Text(gymName)
                    .font(.ob(m.r(1.75), 650))
                    .tracking(-0.01 * m.r(1.75))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            OBIconView(icon: .go, size: m.r(1.8)).opacity(0.45)
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, m.r(1.6))
        .frame(height: m.r(6.2))
        .background(Color.white)
    }

    private var map: some View {
        let lift = CGFloat(pinY.value)
        let wave = CGFloat(ripple.value)
        return Canvas { context, size in
            // Fills the frame and stays centred, as the drawing did.
            let scale = max(size.width / 334, size.height / 150)
            context.translateBy(x: (size.width - 334 * scale) / 2, y: (size.height - 150 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let road = Color(red: 228 / 255, green: 226 / 255, blue: 220 / 255)
            let roads = OBSVGPath.path("M-10 34H344M-10 82H344M-10 130H344M52-10V160M126-10V160M206-10V160M282-10V160")
            context.stroke(roads, with: .color(road), lineWidth: 7)

            let radius = 6 + 20 * wave
            let faded = 0.26 * Double(1 - min(max(wave, 0), 1))
            let ground = CGRect(x: 206 - radius, y: 82 - radius * 0.4, width: radius * 2, height: radius * 0.8)
            context.fill(Path(ellipseIn: ground), with: .color(OBTone.inkColor.opacity(faded)))

            context.translateBy(x: 206, y: 82 + lift)
            let drop = OBSVGPath.path("M0 0C-6-7-14-15-14-25a14 14 0 0 1 28 0C14-15 6-7 0 0Z")
            context.fill(drop, with: .color(OBTone.inkColor))
            context.fill(Path(ellipseIn: CGRect(x: -5.2, y: -30.2, width: 10.4, height: 10.4)), with: .color(.white))
        }
        .accessibilityHidden(true)
    }

    /// The pin hops twice, to say the card can be pressed.
    private func showPin() async {
        guard !calm, !flow.isGymAnswered else { return }
        await flow.coach(
            "pin", after: 0.9, every: 1.25,
            isWanted: { !flow.isGymAnswered && !flow.isSheetOpen && flow.page == .days },
            move: { _ in hop() }
        )
    }

    private func hop() {
        pinY.spring(to: 0, 0.42, 0.55, velocity: -190)
        Task {
            try? await Task.sleep(for: .milliseconds(210))
            guard !layer.isLeaving else { return }
            ripple.set(0)
            ripple.spring(to: 1, 0.9, 1)
        }
    }

    // MARK: The days

    private var countText: String {
        let count = flow.answers.days.count
        let minimum = StreakPolicy.minimumGymDays
        if count == 7 { return "Every day" }
        if count >= minimum { return "\(count) days a week" }
        return count > 0 ? "\(count) picked" : "\(minimum) or more"
    }

    private var dayList: some View {
        let isEnough = flow.answers.days.count >= StreakPolicy.minimumGymDays
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Tap your gym days")
                    .font(.ob(m.r(1.6), 600))
                    .opacity(labelOpacity)
                Spacer(minLength: 0)
                Text(countText)
                    .font(.ob(m.r(1.6), 650))
                    .monospacedDigit()
                    .foregroundStyle(isEnough ? tone.text : tone.secondary)
                    .scaleEffect(CGFloat(countScale.value), anchor: .trailing)
            }
            .foregroundStyle(tone.text)
            .frame(height: m.r(2.8))
            .opacity(areRowsIn ? 1 : 0)
            .animation(.ob(0.4, delay: 0.12, calm: calm), value: areRowsIn)

            VStack(spacing: m.r(0.55)) {
                ForEach(Array(Weekday.allCases.enumerated()), id: \.element) { index, day in
                    dayRow(day, index: index)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Gym days")
        }
    }

    private func dayRow(_ day: Weekday, index: Int) -> some View {
        OBGymDayRow(name: day.obFull, isOn: flow.answers.days.contains(day)) { toggle(day) }
            .scaleEffect(CGFloat(rowScales[index].value))
            .offset(y: areRowsIn || calm ? 0 : m.px(26))
            .opacity(areRowsIn ? 1 : 0)
            .animation(.ob(0.45, delay: 0.16 + Double(index) * 0.045, calm: calm), value: areRowsIn)
    }

    private func toggle(_ day: Weekday) {
        flow.teach("days")
        if flow.answers.days.contains(day) {
            flow.answers.days.remove(day)
        } else {
            flow.answers.days.insert(day)
        }
        OBFeedback.select()
        kickCount()
    }

    private func kickCount() {
        guard !calm else { return }
        countScale.spring(to: 1, 0.32, 0.5, velocity: 2)
    }

    private func useThreeDays() async {
        flow.teach("days")
        let three: [Weekday] = [.monday, .wednesday, .friday]
        for (index, day) in three.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(90)) }
            guard !layer.isLeaving else { return }
            flow.answers.days.insert(day)
            OBFeedback.select()
            kickCount()
        }
    }

    /// The rows press themselves, top to bottom, twice. Once only.
    private func showDays() async {
        guard flow.isGymAnswered, flow.answers.days.isEmpty else { return }
        await flow.coach(
            "days", after: 1.1, every: 1.0,
            isWanted: { flow.answers.days.isEmpty && flow.page == .days },
            move: { _ in Task { await pressRows() } }
        )
    }

    private func pressRows() async {
        if calm {
            withAnimation(.ob(0.2)) { labelOpacity = 0.3 }
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.ob(0.3)) { labelOpacity = 1 }
            return
        }
        for index in rowScales.indices {
            if index > 0 { try? await Task.sleep(for: .milliseconds(55)) }
            guard !layer.isLeaving, flow.answers.days.isEmpty else { return }
            rowScales[index].spring(to: 1, 0.34, 0.5, velocity: -1.3)
        }
    }
}

private struct OBGymDayRow: View {
    let name: String
    let isOn: Bool
    let action: () -> Void

    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: m.r(1.4), style: .continuous)
        let edge = Color(red: 221 / 255, green: 218 / 255, blue: 211 / 255)
        Button(action: action) {
            HStack(spacing: 0) {
                Text(name)
                    .font(.ob(m.r(1.7), 600))
                    .tracking(-0.01 * m.r(1.7))
                Spacer(minLength: 0)
                Text("Gym day")
                    .font(.ob(m.r(1.4), 500))
                    .opacity(isOn ? 1 : 0)
                    .offset(x: isOn || calm ? 0 : m.px(8))
                    .animation(.ob(0.3), value: isOn)
                    .padding(.trailing, m.r(1.1))
                tick
            }
            .foregroundStyle(isOn ? .white : OBTone.inkColor)
            .padding(.leading, m.r(1.7))
            .padding(.trailing, m.r(1.4))
            .frame(height: m.r(4.7))
            .background(isOn ? OBTone.inkColor : .white, in: shape)
            .overlay { shape.strokeBorder(isOn ? .clear : edge, lineWidth: 1) }
            .animation(.easeOut(duration: 0.18), value: isOn)
            .contentShape(.rect)
        }
        .buttonStyle(OBPressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var tick: some View {
        let ring = Color(red: 185 / 255, green: 182 / 255, blue: 174 / 255)
        return ZStack {
            Circle().fill(isOn ? .white : .clear)
            Circle().strokeBorder(isOn ? .clear : ring, lineWidth: m.r(0.18))
            OBIconView(icon: .tick, size: m.r(1.7))
                .foregroundStyle(OBTone.inkColor)
                .scaleEffect(isOn ? 1 : 0.4)
                .opacity(isOn ? 1 : 0)
                .animation(.ob(0.3, isOn ? 0.55 : 1, calm: calm), value: isOn)
        }
        .frame(width: m.r(2.5), height: m.r(2.5))
    }
}
