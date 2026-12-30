import Observation
import SwiftUI
import UIKit

/// The one object that lives through the whole onboarding.
///
/// It is a combination lock while you answer, the clock you spin, the Alarm
/// page's own dial, and the ring of 66 visits around the logo. It is never
/// replaced, only moved: `pose` says where, the springs take it there.
@Observable
@MainActor
final class OBDial {
    nonisolated enum Channel: Int, CaseIterable, Sendable {
        /// Centre, diameter (points) and turn (degrees).
        case x, y, z, angle
        /// Everything, numbers, face, sleep and gym bars, gym bar only.
        case all, numbers, face, bars, gym
        /// 1 on a light page.
        case light
        /// Progress along the arc, the needle, the sky.
        case progress, needle, sky
        /// The dial fills from the top (missed days), and how much.
        case fillMode, fill
        /// The ring of visits and how many are lit.
        case visits, visitCount
        /// The logo and its width in points.
        case logo, logoWidth
        /// Bedtime, wake-up, gym and session, in minutes that never wrap.
        case bed, wake, train, session
        /// The logo's turn (-1 to 1) and how far it has opened (0 to 1).
        case yaw, unlock

        var isGeometry: Bool {
            switch self {
            case .x, .y, .z, .angle, .logoWidth, .bed, .wake, .train, .session, .yaw: true
            default: false
            }
        }

        var tolerance: Double {
            switch self {
            case .x, .y, .z, .angle, .logoWidth: 0.1
            default: 0.002
            }
        }
    }

    /// All the numbers at once, so one frame draws one moment.
    private(set) var values: [Double]
    /// Goes up when a picture of the logo has loaded, so it is drawn.
    private(set) var logoFrames: [Int: UIImage] = [:]

    @ObservationIgnored private var springs: [OBSpringValue]
    @ObservationIgnored private var delayed: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored var metrics: OBMetrics = .placeholder
    @ObservationIgnored var isCalm = false
    /// How far the hanging dial has turned, one bit further with every page.
    @ObservationIgnored private var combination: Double = 0
    @ObservationIgnored private var isPlaced = false

    init() {
        var start = [Double](repeating: 0, count: Channel.allCases.count)
        start[Channel.x.rawValue] = 195
        start[Channel.y.rawValue] = -20
        start[Channel.z.rawValue] = 590
        start[Channel.logoWidth.rawValue] = 100
        start[Channel.bed.rawValue] = 1350
        start[Channel.wake.rawValue] = 1815
        start[Channel.train.rawValue] = 1860
        start[Channel.session.rawValue] = 60
        values = start
        springs = Channel.allCases.map { OBSpringValue(start[$0.rawValue], tolerance: $0.tolerance) }
    }

    subscript(_ channel: Channel) -> Double { values[channel.rawValue] }
    func target(_ channel: Channel) -> Double { springs[channel.rawValue].target }

    /// Puts one number there now.
    func set(_ channel: Channel, _ value: Double) {
        springs[channel.rawValue].set(value)
        values[channel.rawValue] = value
    }

    /// Sends numbers somewhere on a spring, from wherever they are.
    func spring(
        _ goals: [Channel: Double],
        _ response: Double = 0.5,
        _ damping: Double = 1,
        velocity: [Channel: Double] = [:],
        delay: Double = 0
    ) {
        guard delay > 0 else {
            begin(goals, response, damping, velocity)
            return
        }
        let key = goals.keys.map(\.rawValue).min() ?? 0
        delayed[key]?.cancel()
        delayed[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.begin(goals, response, damping, velocity)
        }
    }

    private func begin(_ goals: [Channel: Double], _ response: Double, _ damping: Double, _ velocity: [Channel: Double]) {
        for (channel, goal) in goals {
            let index = channel.rawValue
            if isCalm, channel.isGeometry {
                springs[index].set(goal)
                values[index] = goal
            } else {
                springs[index].spring(
                    to: goal,
                    response: isCalm ? min(response, 0.22) : response,
                    damping: isCalm ? 1 : damping,
                    velocity: isCalm ? nil : velocity[channel]
                )
            }
        }
        OBTicker.shared.run(self) { [weak self] dt in self?.step(dt) ?? false }
    }

    private func step(_ dt: Double) -> Bool {
        var next = values
        var isMoving = false
        for index in springs.indices where springs[index].isMoving {
            if springs[index].step(dt) { isMoving = true }
            next[index] = springs[index].value
        }
        values = next
        return isMoving
    }

    // MARK: Where it is

    /// Another number of the combination: called once per page.
    func turn(_ direction: CGFloat) {
        combination += Double(direction) * (37 + (combination * 7).truncatingRemainder(dividingBy: 23))
    }

    /// The same turn, measured from where the dial already is.
    func nearest(_ angle: Double, to other: Double? = nil) -> Double {
        let from = other ?? self[.angle]
        return angle + ((from - angle) / 360).rounded() * 360
    }

    func pose(for page: OBPage, anchors: [OBAnchorKey: CGRect]) {
        let m = metrics
        let u = Double(m.unit)
        let light = page.tone == .light ? 1.0 : 0.0
        let middle = Double(m.size.width) / 2

        func look(_ on: [Channel: Double], _ response: Double = 0.5) {
            var goals: [Channel: Double] = [
                .numbers: 0, .face: 0, .bars: 0, .needle: 0, .sky: 0,
                .fillMode: 0, .visits: 0, .logo: 0, .light: light,
            ]
            goals.merge(on) { $1 }
            spring(goals, response)
        }
        func move(_ goals: [Channel: Double], _ response: Double, _ damping: Double = 1) {
            // The first place it ever takes is not a journey.
            if !isPlaced {
                for (channel, goal) in goals { set(channel, goal) }
                isPlaced = true
            } else {
                spring(goals, response, damping)
            }
        }

        switch page.pose {
        case .hidden:
            spring([.all: 0, .logo: 0, .visits: 0], 0.35)

        case .hang:
            let below = anchors[.hang].map { Double($0.minY) } ?? Double(m.safeTop + m.r(page.top))
            let z = 59 * u
            let wasBig = self[.face] > 0.3
            move(
                [.x: middle, .y: below - 1.5 * u - 0.288 * z, .z: z, .angle: nearest(-combination)],
                wasBig ? 0.9 : 0.7, wasBig ? 1 : 0.74
            )
            look([.all: 1, .needle: 0.9, .progress: page.progress])

        case .around:
            guard let chain = anchors[.chain] else { return }
            move([.x: middle, .y: Double(chain.minY) + 4.2 * u, .z: 62 * u, .angle: nearest(-combination - 40)], 1.6)
            look([.all: 0.55, .progress: 0], 0.9)

        case .missed:
            guard let ring = anchors[.missRing] else { return }
            move([.x: middle, .y: Double(ring.midY), .z: 47 * u], 0.75)
            look([.all: 1, .fillMode: 1])

        case .big:
            let z = 78 * u
            move([.x: middle, .y: Double(m.safeTop) + 36.8 * u + z / 2 - 2 * u, .z: z], 1)
            look([.all: 1, .numbers: 1, .face: 1, .bars: 1, .sky: 1, .gym: page == .train ? 1 : 0, .progress: 0], 0.7)

        case .card:
            guard let slot = anchors[.dialSlot] else { return }
            move([.x: Double(slot.midX), .y: Double(slot.midY), .z: Double(slot.height), .angle: nearest(0)], 1.15, 0.93)
            look([.all: 1, .numbers: 1, .face: 1, .bars: 1, .gym: 1], 0.62)

        case .visits:
            guard let ring = anchors[.visitRing] else { return }
            let height = Double(ring.height)
            move([.x: Double(ring.midX), .y: Double(ring.midY), .z: height / 2 / 0.288, .angle: nearest(0)], 0.9)
            look([.all: 0, .visits: 1, .logo: 1, .logoWidth: height * 0.8], 0.7)

        case .emblem:
            guard let slot = anchors[.emblemSlot] else { return }
            let height = Double(slot.height)
            move([.x: Double(slot.midX), .y: Double(slot.midY), .z: height / 2 / 0.288, .angle: nearest(0)], 0.8)
            look([.all: 0, .visits: 1, .logo: 1, .logoWidth: height * 0.8], 0.55)
        }
    }

    // MARK: The logo in the middle

    @ObservationIgnored private var logoGrab: Double?

    /// The finger takes the logo and turns it.
    func turnLogo(by points: CGFloat) {
        if logoGrab == nil {
            logoGrab = self[.yaw]
            OBFeedback.soft()
        }
        var yaw = (logoGrab ?? 0) + Double(points / metrics.r(17))
        if abs(yaw) > 1 {
            let over = abs(yaw) - 1
            yaw = (yaw < 0 ? -1 : 1) * (1 + (1 - 1 / (over * 0.55 + 1)) * 0.2)
        }
        set(.yaw, yaw)
    }

    /// It swings back like a heavy pendant.
    func releaseLogo(velocity: CGFloat) {
        guard logoGrab != nil else { return }
        logoGrab = nil
        let speed = Double(velocity / metrics.r(17))
        spring([.yaw: 0], 1.1, 0.34, velocity: [.yaw: min(9, max(-9, speed))])
    }

    /// 33 pictures of the logo turning, then 9 of it opening.
    nonisolated static let logoNames: [String] =
        (0...32).map { String(format: "ob_logo_y%02d", $0) } + (1...9).map { String(format: "ob_logo_u%02d", $0) }

    /// Seen from the front.
    nonisolated private static let front = 16

    /// Loads the logo off the main thread. The front is there at once, so the
    /// ring is never empty, and the rest follows: well before it is needed in
    /// the onboarding, or right away where the price is the first page.
    func loadLogo(isNeededNow: Bool) {
        guard logoFrames.isEmpty else { return }
        if isNeededNow, let image = Self.picture(Self.logoNames[Self.front]) { logoFrames = [Self.front: image] }
        Task { [weak self] in
            let frames = await Task.detached(priority: isNeededNow ? .userInitiated : .utility) { Self.decodeLogo() }.value
            self?.logoFrames = frames
        }
    }

    nonisolated private static func decodeLogo() -> [Int: UIImage] {
        var frames: [Int: UIImage] = [:]
        for (index, name) in logoNames.enumerated() {
            guard let image = picture(name) else { continue }
            frames[index] = image.preparingForDisplay() ?? image
        }
        return frames
    }

    nonisolated private static func picture(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return UIImage(data: data)
    }

    /// The picture for the logo's turn and opening right now.
    var logoFrame: UIImage? {
        let open = self[.unlock]
        if open > 0.02 {
            let step = Int(min(9, max(0, open * 9)))
            return logoFrames[step < 1 ? Self.front : 32 + step] ?? logoFrames[Self.front]
        }
        let yaw = min(1, max(-1, self[.yaw]))
        return logoFrames[min(32, max(0, Int(((yaw + 1) * 16).rounded())))] ?? logoFrames[Self.front]
    }
}
