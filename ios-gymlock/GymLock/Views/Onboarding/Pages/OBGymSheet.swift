import CoreLocation
import SwiftUI

/// Why location is needed (once, before Apple asks), then the gym search.
struct OBGymSheet: View {
    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.dismiss) private var dismiss

    private enum Step { case reason, search }

    @State private var step: Step?
    @State private var reasonHeight: CGFloat = 0

    private var current: Step {
        step ?? (flow.system.needsLocationQuestion ? .reason : .search)
    }

    var body: some View {
        content
            .environment(\.obTone, .light)
            .preferredColorScheme(.light)
            .presentationBackground(OBTone.light.background)
            .presentationCornerRadius(m.r(3))
            .presentationDetents(detents)
            .presentationDragIndicator(.hidden)
            .interactiveDismissDisabled(current == .reason)
            .dynamicTypeSize(.large)
            .onAppear {
                if step == nil { step = current }
            }
    }

    private var detents: Set<PresentationDetent> {
        guard current == .reason else { return [.large] }
        return [.height(reasonHeight > 0 ? reasonHeight : m.r(62))]
    }

    @ViewBuilder
    private var content: some View {
        if current == .reason {
            ScrollView {
                OBGymReason {
                    withAnimation(.ob(0.42, 0.9)) { step = .search }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { reasonHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            OBGymFinder(
                onPick: { gym in pick(gym) },
                onLater: { later() }
            )
        }
    }

    private func pick(_ gym: GymLocation) {
        flow.system.save(gym: gym)
        OBFeedback.success()
        if flow.page == .setup { flow.show("\(gym.name) saved.") }
        dismiss()
    }

    private func later() {
        if flow.system.gym == nil { flow.answers.addsGymLater = true }
        dismiss()
    }
}

/// The grey pill of a sheet. Hidden, it still keeps its room.
private struct OBSheetGrab: View {
    var isShown = true

    @Environment(\.ob) private var m

    var body: some View {
        Capsule()
            .fill(Color(red: 207 / 255, green: 205 / 255, blue: 199 / 255))
            .frame(width: m.r(3.8), height: m.r(0.5))
            .frame(maxWidth: .infinity)
            .frame(height: m.r(3.4))
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(true)
    }
}

// MARK: - The reason

/// One button and no way around Apple's question, as Apple requires.
private struct OBGymReason: View {
    let onDone: () -> Void

    @Environment(OBFlow.self) private var flow
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    @State private var isAsking = false

    private static let title = "Get to the gym. Your apps unlock."

    var body: some View {
        VStack(spacing: 0) {
            OBSheetGrab(isShown: false)
            OBGymWalk()
            heading
                .padding(.top, m.r(0.4))
                .padding(.bottom, m.r(0.8))
            Text("That’s why GymLock asks for your location.")
                .font(.ob(m.r(1.65), 400))
                .foregroundStyle(tone.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            rows.padding(.top, m.r(1.8))
            Text("You can change this anytime in Settings.")
                .font(.ob(m.r(1.4), 400))
                .foregroundStyle(tone.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, m.r(1.4))
            OBSheetButton(title: "Continue", isBusy: isAsking) { ask() }
                .padding(.top, m.r(1.6))
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, m.r(2.2))
        .padding(.bottom, m.r(1.6))
        .frame(width: m.column)
        .frame(maxWidth: .infinity)
    }

    private var heading: some View {
        let size = m.r(2.6)
        let tracking = -0.02 * size
        let words = OBWords.split(Self.title)
        return OBWordLayout(
            lineHeight: size * 1.14,
            space: OBType.width(" ", size: size, weight: 700, tracking: tracking),
            alignment: .center
        ) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                Text(word.word)
                    .font(.ob(size, 700))
                    .tracking(tracking)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.title)
        .accessibilityAddTraits(.isHeader)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            row(.find, "Find gyms near you")
            row(.pin, "Know when you reach your gym")
            row(.lock, "Unlock your apps when you arrive", isLast: true)
        }
    }

    private func row(_ icon: OBIcon, _ text: String, isLast: Bool = false) -> some View {
        OBRow(icon: icon, padding: 1.2, minHeight: 5.2, isLast: isLast) {
            Text(text)
                .font(.ob(m.r(1.65), 600))
                .tracking(-0.01 * m.r(1.65))
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            EmptyView()
        }
    }

    private func ask() {
        guard !isAsking else { return }
        isAsking = true
        Task {
            await flow.system.askWhileUsing()
            isAsking = false
            onDone()
        }
    }
}

/// A dot walks to the gym and the lock opens. Plays once.
private struct OBGymWalk: View {
    @Environment(\.ob) private var m
    @Environment(\.accessibilityReduceMotion) private var calm

    @State private var walk = OBDriver(0)
    @State private var wave = OBDriver(0)
    @State private var hasStarted = false
    @State private var isOpen = false

    var body: some View {
        // The drawing is 300 by 92, and one of its points is one design pixel.
        ZStack(alignment: .topLeading) {
            road
            OBLockView(isOpen: isOpen, size: m.px(24), color: .white)
                .offset(x: m.px(234), y: m.px(45))
            walker
        }
        .frame(width: m.px(300), height: m.px(92))
        .accessibilityHidden(true)
        .task { await play() }
    }

    private var road: some View {
        let progress = CGFloat(min(max(walk.value, 0), 1))
        let ring = CGFloat(wave.value)
        let started = hasStarted
        return Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 92)
            var line = Path()
            line.move(to: CGPoint(x: 46, y: 58))
            line.addLine(to: CGPoint(x: 246, y: 58))
            let dashed = Color(red: 217 / 255, green: 214 / 255, blue: 206 / 255)
            context.stroke(line, with: .color(dashed), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 10]))
            if started {
                var done = Path()
                done.move(to: CGPoint(x: 46, y: 58))
                done.addLine(to: CGPoint(x: 46.1 + 152 * progress, y: 58))
                context.stroke(done, with: .color(OBTone.inkColor), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            let radius = 22 + 22 * ring
            let faded = 0.22 * Double(1 - min(max(ring, 0), 1))
            context.fill(Self.circle(246, radius), with: .color(OBTone.inkColor.opacity(faded)))
            context.fill(Self.circle(246, 25), with: .color(OBTone.inkColor))
        }
    }

    private var walker: some View {
        let x = 46 + 152 * CGFloat(min(max(walk.value, 0), 1))
        return Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 92)
            context.fill(Self.circle(x, 21), with: .color(OBTone.inkColor.opacity(0.12)))
            context.fill(Self.circle(x, 11), with: .color(OBTone.inkColor))
            context.fill(Self.circle(x, 5), with: .color(.white))
        }
    }

    private static func circle(_ x: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: 58 - radius, width: radius * 2, height: radius * 2))
    }

    private func play() async {
        walk.isCalm = calm
        wave.isCalm = calm
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        hasStarted = true
        walk.spring(to: 1, 1.3, 1)
        try? await Task.sleep(for: .milliseconds(calm ? 100 : 1050))
        guard !Task.isCancelled else { return }
        isOpen = true
        OBFeedback.soft()
        walk.spring(to: 1, 0.8, 1)
        wave.spring(to: 1, 0.8, 1)
    }
}

// MARK: - The search

private struct OBGymFinder: View {
    let onPick: (GymLocation) -> Void
    let onLater: () -> Void

    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone

    @State private var search = GymSearchService()
    @State private var term = ""
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var isLocating = false
    /// The current search has come back.
    @State private var hasAnswer = false
    @FocusState private var isFocused: Bool

    private var typed: String { term.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// With nothing typed yet, what is near.
    private var query: String {
        if typed.count >= 2 { return typed }
        return coordinate == nil ? "" : "gym"
    }

    private var results: [GymSearchResult] {
        guard typed.count < 2 else { return search.results }
        return search.results.sorted { ($0.distance ?? .greatestFiniteMagnitude) < ($1.distance ?? .greatestFiniteMagnitude) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OBSheetGrab()
            Text("Find your gym")
                .font(.ob(m.r(2.2), 700))
                .tracking(-0.02 * m.r(2.2))
                .foregroundStyle(tone.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, m.r(1.4))
            field.padding(.bottom, m.r(0.8))
            list
            OBSheetButton(title: "I’ll add it later in Profile", isQuiet: true, action: onLater)
                .padding(.top, m.r(0.4))
        }
        .padding(.horizontal, m.r(2.2))
        .padding(.bottom, m.r(1.6))
        .frame(width: m.column)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: term) { _, _ in run() }
        .onChange(of: search.isSearching) { _, isSearching in
            if !isSearching { hasAnswer = true }
        }
        .task { await locate() }
        .onDisappear { search.clear() }
    }

    private var field: some View {
        HStack(spacing: m.r(1)) {
            OBIconView(icon: .find, size: m.r(1.8))
                .opacity(0.5)
            TextField("Search by name or address", text: $term)
                .font(.ob(max(16, m.r(1.65)), 400))
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .accessibilityLabel("Search gyms")
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, m.r(1.4))
        .frame(height: max(m.r(4.8), 44))
        .background(Color(red: 234 / 255, green: 232 / 255, blue: 226 / 255), in: .rect(cornerRadius: m.r(1.4), style: .continuous))
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if results.isEmpty {
                    empty
                } else {
                    ForEach(results) { result in
                        row(result)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxHeight: .infinity)
    }

    /// Nothing to show: waiting, nothing found, no connection, or nothing typed.
    @ViewBuilder
    private var empty: some View {
        if query.isEmpty {
            if isLocating { spinner }
            note("Type your gym’s name or street. This works without location.")
        } else if let failure = search.failureMessage, !search.isSearching {
            if failure.contains("connection") {
                note("Couldn’t search just now. Check your connection?")
            } else {
                note("No gym with that name. Try the street name.")
            }
        } else if hasAnswer, !search.isSearching {
            // The service gave up without saying why.
            note("Couldn’t search just now. Check your connection?")
        } else {
            spinner
        }
    }

    private var spinner: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.top, m.r(2))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.ob(m.r(1.65), 400))
            .foregroundStyle(tone.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, m.r(2))
    }

    private func row(_ result: GymSearchResult) -> some View {
        Button {
            isFocused = false
            onPick(result.asGymLocation())
        } label: {
            OBRow(icon: .pin, isLast: result.id == results.last?.id) {
                VStack(alignment: .leading, spacing: m.r(0.3)) {
                    Text(result.name)
                        .font(.ob(m.r(1.75), 600))
                        .tracking(-0.01 * m.r(1.75))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    // Two branches share a name; the street tells them apart.
                    if !result.subtitle.isEmpty {
                        Text(result.subtitle)
                            .font(.ob(m.r(1.4), 400))
                            .foregroundStyle(tone.secondary)
                            .lineLimit(1)
                    }
                }
            } trailing: {
                Text(result.distanceLabel ?? "")
                    .font(.ob(m.r(1.4), 400))
                    .foregroundStyle(tone.secondary)
                    .monospacedDigit()
            }
            .foregroundStyle(tone.text)
        }
        .buttonStyle(OBPressStyle())
    }

    private func run() {
        hasAnswer = false
        if query.isEmpty {
            search.clear()
        } else {
            search.search(query, near: coordinate)
        }
    }

    private func locate() async {
        let manager = CLLocationManager()
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        if let known = manager.location?.coordinate {
            coordinate = known
            run()
            return
        }
        // Just allowed: there is no position yet, so wait for the first one.
        isLocating = true
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                guard let location = update.location else { continue }
                coordinate = location.coordinate
                run()
                break
            }
        } catch {}
        isLocating = false
    }
}
