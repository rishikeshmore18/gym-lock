import AudioToolbox
import UIKit

/// Everything the onboarding makes you feel and hear, in one place.
///
/// A haptic and its sound are one event here, fired by the same line, so they
/// can never drift apart. Sounds are short interface sounds: they follow the
/// ringer switch, mix with music and never touch the audio session, which the
/// alarm and the camera own.
@MainActor
enum OBFeedback {
    // MARK: Touch

    /// A button was pressed and let go.
    static func tap() {
        light.impactOccurred(intensity: 0.8)
        light.prepare()
        OBSound.tap.play()
    }

    /// Finger down on something that can be held or dragged.
    static func soft() {
        gentle.impactOccurred(intensity: 0.7)
        gentle.prepare()
    }

    /// A choice changed.
    static func select() {
        choice.selectionChanged()
        choice.prepare()
        OBSound.select.play()
    }

    /// Something that starts: recording, the lock closing.
    static func medium() {
        firm.impactOccurred(intensity: 0.9)
        firm.prepare()
    }

    /// The moment something is done and right.
    static func success() {
        Haptics.commit()
        OBSound.success.play()
    }

    /// Done, without the chime. For a second success close to another.
    static func commit() {
        Haptics.commit()
    }

    /// The finger met an edge.
    static func boundary() {
        rigid.impactOccurred(intensity: 0.85)
        rigid.prepare()
    }

    /// One of the three steps while the commit button fills.
    static func holdStep(_ step: Int) {
        firm.impactOccurred(intensity: 0.45 + CGFloat(step) * 0.17)
        firm.prepare()
        OBSound.tick.play()
    }

    // MARK: Dials

    /// The finger takes hold of a dial.
    static func grab() {
        firm.impactOccurred(intensity: 0.9)
        rigid.prepare()
        choice.prepare()
        firm.prepare()
        OBSound.grab.play()
    }

    /// One small notch. Called by `OBNotches`, never on every frame.
    static func notch() {
        rigid.impactOccurred(intensity: 0.42)
        rigid.prepare()
        OBSound.tick.play()
    }

    /// A big notch: the hour, or a whole day.
    static func bigNotch() {
        rigid.impactOccurred(intensity: 0.8)
        rigid.prepare()
        OBSound.notch.play()
    }

    /// The bar in your hand starts to push the other one.
    static func contact() {
        light.impactOccurred(intensity: 1)
        light.prepare()
        OBSound.notch.play()
    }

    static func release() {
        firm.impactOccurred(intensity: 0.6)
        firm.prepare()
        OBSound.release.play()
    }

    // MARK: Scenes

    static func lock() {
        firm.impactOccurred(intensity: 1)
        rigid.impactOccurred(intensity: 0.7)
        firm.prepare()
        OBSound.lock.play()
    }

    static func unlock() {
        Haptics.glassBreak()
        OBSound.unlock.play()
    }

    /// Warms every generator and loads every sound, so the first one of each
    /// is as quick as the rest.
    static func prepare() {
        [light, gentle, firm, rigid].forEach { $0.prepare() }
        choice.prepare()
        Haptics.prepareGlassBreak()
        OBSound.allCases.forEach { $0.load() }
    }

    static func shutdown() { OBSound.unloadAll() }

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let gentle = UIImpactFeedbackGenerator(style: .soft)
    private static let firm = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let choice = UISelectionFeedbackGenerator()
}

/// The notches of one dial. Turns a moving value into clicks: one per small
/// step, a stronger one on every whole number, and never faster than a hand
/// can feel.
@MainActor
struct OBNotches {
    /// Size of a small step, in the dial's own unit.
    var step: Double
    /// Every this many small steps is a big one.
    var bigEvery: Int
    private var index: Int?
    private var lastAt: CFTimeInterval = 0

    init(step: Double, bigEvery: Int) {
        self.step = step
        self.bigEvery = max(1, bigEvery)
    }

    /// Tells the notches where the dial is. `isAudible` is false while the
    /// page moves the dial by itself on arrival.
    mutating func move(to value: Double, isAudible: Bool = true) {
        let now = Int((value / step).rounded(.down))
        defer { index = now }
        guard let index, index != now, isAudible else { return }
        let time = CACurrentMediaTime()
        // A fast throw passes dozens of notches. Every one of them would be a
        // buzz, so only what can be told apart is played.
        guard time - lastAt > 0.028 else { return }
        lastAt = time
        let crossed = min(index, now) + 1...max(index, now)
        if crossed.contains(where: { $0 % bigEvery == 0 }) {
            OBFeedback.bigNotch()
        } else {
            OBFeedback.notch()
        }
    }

    mutating func reset() { index = nil }
}

/// The onboarding's own sounds, made for it and shipped with it.
enum OBSound: String, CaseIterable {
    /// Small notch of a dial.
    case tick
    /// Whole-number notch.
    case notch
    case grab
    case release
    case tap
    case select
    /// A letter or a word lights up.
    case light
    /// A page opens out of the button.
    case open
    case lock
    case unlock
    /// A small knock: a dot falls, a pin lands.
    case drop
    /// The dots come back.
    case rise
    case success
    /// The wall, taps one to four, and the fall.
    case hit1, hit2, hit3, hit4, collapse
    /// Pieces of the stone meet.
    case stone
    case shatter
    /// A sun comes up.
    case dawn

    /// Set to false to run the onboarding without any sound.
    static let isEnabled = true

    private static var loaded: [OBSound: SystemSoundID] = [:]

    func load() {
        guard Self.isEnabled, Self.loaded[self] == nil,
              let url = Bundle.main.url(forResource: "ob_\(rawValue)", withExtension: "wav")
        else { return }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return }
        Self.loaded[self] = id
    }

    func play() {
        guard Self.isEnabled else { return }
        load()
        guard let id = Self.loaded[self] else { return }
        AudioServicesPlaySystemSound(id)
    }

    static func unloadAll() {
        loaded.values.forEach { AudioServicesDisposeSystemSoundID($0) }
        loaded = [:]
    }
}
