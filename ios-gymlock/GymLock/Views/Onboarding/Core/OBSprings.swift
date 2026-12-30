import Observation
import QuartzCore
import UIKit

/// One number on a spring: where it is, how fast it moves, where it is going.
///
/// The dial, the clocks and the graph are drawn by hand, so they need the
/// value itself on every frame, and a finger must be able to take it over
/// mid-flight. SwiftUI's own springs give neither.
nonisolated struct OBSpringValue: Sendable {
    var value: Double
    var velocity: Double = 0
    var target: Double
    private var stiffness: Double = 0
    private var damping: Double = 0
    private(set) var isMoving = false
    /// How close counts as arrived. Degrees and points need less than fades.
    var tolerance: Double

    init(_ value: Double, tolerance: Double = 0.002) {
        self.value = value
        target = value
        self.tolerance = tolerance
    }

    mutating func set(_ new: Double) {
        value = new
        target = new
        velocity = 0
        isMoving = false
    }

    mutating func spring(to new: Double, response: Double, damping ratio: Double, velocity start: Double? = nil) {
        target = new
        let omega = 2 * Double.pi / max(response, 0.01)
        stiffness = omega * omega
        damping = 2 * ratio * omega
        if let start { velocity = start }
        isMoving = true
    }

    /// Moves on by `dt` seconds. Returns whether it is still moving.
    mutating func step(_ dt: Double) -> Bool {
        guard isMoving else { return false }
        let count = max(1, Int((dt / 0.004).rounded(.up)))
        let h = dt / Double(count)
        for _ in 0..<count {
            velocity += (-stiffness * (value - target) - damping * velocity) * h
            value += velocity * h
        }
        if abs(value - target) < tolerance, abs(velocity) < tolerance * 20 {
            value = target
            velocity = 0
            isMoving = false
        }
        return isMoving
    }
}

/// The one screen-refresh clock the hand-drawn parts share. It stops by
/// itself when nothing moves, so a still page costs nothing.
@MainActor
final class OBTicker {
    static let shared = OBTicker()

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var clients: [ObjectIdentifier: (Double) -> Bool] = [:]

    private init() {}

    /// Runs `step` on every frame until it returns false.
    func run(_ owner: AnyObject, step: @escaping (Double) -> Bool) {
        clients[ObjectIdentifier(owner)] = step
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        last = 0
        self.link = link
    }

    func stop(_ owner: AnyObject) {
        clients[ObjectIdentifier(owner)] = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        // A dropped frame moves things a little less, never in one jump.
        let dt = last == 0 ? 1.0 / 60 : min(0.034, max(0, now - last))
        last = now
        for (id, step) in clients where !step(dt) {
            clients[id] = nil
        }
        if clients.isEmpty {
            self.link?.invalidate()
            self.link = nil
        }
    }
}

/// A single sprung number a page can own, with a call on every frame.
@Observable
@MainActor
final class OBDriver {
    private(set) var value: Double
    @ObservationIgnored private var spring: OBSpringValue
    @ObservationIgnored var onFrame: ((Double) -> Void)?
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Reduce Motion: springs become a short, flat move.
    @ObservationIgnored var isCalm = false

    init(_ value: Double, tolerance: Double = 0.002) {
        self.value = value
        spring = OBSpringValue(value, tolerance: tolerance)
    }

    var target: Double { spring.target }
    var velocity: Double { spring.velocity }

    /// Puts the value there now, for a finger that holds it.
    func set(_ new: Double) {
        pending?.cancel()
        OBTicker.shared.stop(self)
        spring.set(new)
        publish()
    }

    func spring(to new: Double, _ response: Double = 0.42, _ damping: Double = 1, velocity: Double? = nil, delay: Double = 0) {
        pending?.cancel()
        guard delay > 0 else {
            begin(new, response, damping, velocity)
            return
        }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.begin(new, response, damping, velocity)
        }
    }

    func stop() {
        pending?.cancel()
        OBTicker.shared.stop(self)
        spring.set(spring.value)
    }

    private func begin(_ new: Double, _ response: Double, _ damping: Double, _ velocity: Double?) {
        spring.spring(
            to: new,
            response: isCalm ? min(response, 0.22) : response,
            damping: isCalm ? 1 : damping,
            velocity: isCalm ? nil : velocity
        )
        OBTicker.shared.run(self) { [weak self] dt in
            guard let self else { return false }
            _ = spring.step(dt)
            publish()
            // Read again: a frame callback may have sent it somewhere new.
            return spring.isMoving
        }
    }

    private func publish() {
        value = spring.value
        onFrame?(spring.value)
    }
}
