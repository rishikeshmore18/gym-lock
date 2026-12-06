//
//  PhotoStepModel.swift
//  GymLock · the home workout photo step (shared contract)
//
//  After "finish", when Apple Health has no workout, the photo is the only proof of a home workout,
//  so it is taken right away (FLOW, Flow 4, Rishi 2026-12-06). The host (HomeWorkoutPhotoView) owns
//  the camera, the timing, the review, the person check and the sheets. A stage draws the art and
//  the message for one card style: Ridge plays first light, Matrix plays swarm.
//
//  A stage is a pure function of `PhotoStepClock`: it owns no timers, so a resumed app lands on the
//  right frame without replaying a beat.
//
//  Approved prototype: docs/prototypes/home-workout-photo-step.html
//

import SwiftUI

// MARK: - Beats

/// The photo step's beats, in order.
enum PhotoStepBeat: Equatable, Sendable {
    /// The art turns the workout scene into the camera (Ridge: the sky dims and the sun drops into
    /// the shutter. Matrix: the dots close into a lens). The camera warms up underneath.
    case art
    /// The message is up for 4.5 s (a tap skips it). The camera stays blurred and dim behind it.
    case message
    /// The message leaves and the camera comes into focus (Matrix: the lens opens past the edges).
    case opening
    /// The live camera. Stages draw only what stays on the camera (Matrix: the faint grid).
    case live
}

/// Everything a stage draws from.
struct PhotoStepClock: Equatable {
    let beat: PhotoStepBeat
    /// Seconds since this beat began.
    let age: Double
    /// 0...1 fill of the message's line (only moves in .message).
    let messageProgress: Double
    /// Full-screen size, safe areas included.
    let size: CGSize
    let safeTop: CGFloat
    let safeBottom: CGFloat
    /// Where the host draws the shutter, in full-screen coordinates.
    let shutterCenter: CGPoint
    let reduceMotion: Bool
    /// Absolute time, for tiny idle motion only.
    let now: Double

    /// 0...1 progress through the current beat, for a beat of `duration` seconds.
    func progress(_ duration: Double) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, age / duration))
    }
}

/// The two lines every stage shows. Real data only.
struct PhotoStepMessage: Equatable {
    let title: String
    let body: String
}

// MARK: - Timing

enum PhotoStepTiming {
    /// The art beat per card style. Reduce Motion: a cross-fade.
    static let artRidge: Double = 1.1
    static let artMatrix: Double = 1.2
    static let artReduceMotion: Double = 0.25
    /// About 15 words: 3 to 5 s is the reading guidance for 10 to 20 words.
    static let message: Double = 4.5
    static let opening: Double = 0.6
    static let openingReduceMotion: Double = 0.25

    static func artDuration(_ style: HeroCardStyle, reduceMotion: Bool) -> Double {
        if reduceMotion { return artReduceMotion }
        return style == .matrix ? artMatrix : artRidge
    }

    static func openingDuration(reduceMotion: Bool) -> Double {
        reduceMotion ? openingReduceMotion : opening
    }

    /// The whole intro. Coming back later than this goes straight to the live camera.
    static func introDuration(_ style: HeroCardStyle, reduceMotion: Bool) -> Double {
        artDuration(style, reduceMotion: reduceMotion) + message + openingDuration(reduceMotion: reduceMotion)
    }
}

// MARK: - Copy (lowercase, no em dashes)

enum PhotoStepCopy {
    static let title = "couldn't detect your workout."

    /// The second line. The streak number is the user's real current streak in weeks; 0 has its own
    /// line, never "0-week". The hyphen is non-breaking so "6-week" never splits.
    static func body(streakWeeks: Int) -> String {
        streakWeeks > 0
            ? "take a quick photo to count it. your \(streakWeeks)\u{2011}week streak stays safe."
            : "take a quick photo to count it. it starts your streak."
    }

    static func message(streakWeeks: Int) -> PhotoStepMessage {
        PhotoStepMessage(title: title, body: body(streakWeeks: streakWeeks))
    }

    static let frameHint = "get yourself in the frame."
    static func timeLeft(_ text: String) -> String { "\(text) left" }
    static let looking = "looking for you"
    static let counted = "counted."
    static let noPerson = "can't see you in it. try again."
    static let notSaved = "that photo didn't save. try again."
    static let retake = "Retake"
    static let usePhoto = "Use Photo"

    static let declineTitle = "don't count it?"
    static let declineMessage = "today's home workout won't count."
    static let decline = "don't count it"
    static let keepGoing = "take photo"

    static let expiredTitle = "the 10 minutes are up."
    static let expiredBody = "today didn't count. a 20-min apple health workout today still counts it."
    static let ok = "ok"

    static let cameraOffTitle = "camera access is off"
    static let cameraOffBody = "the photo is the proof for a home workout. it stays on this iPhone."
    static let openSettings = "open settings"
}

// MARK: - The shutter

/// The shutter, drawn the same by the host (live camera) and by the Ridge stage (the sun lands as
/// it), so the hand-over has no jump.
enum PhotoShutterMetrics {
    /// Outer ring diameter.
    static let diameter: CGFloat = 78
    static let ringWidth: CGFloat = 4
    /// Inner disc diameter.
    static let disc: CGFloat = 62
    /// Distance from the bottom safe edge to the shutter's centre.
    static let bottomInset: CGFloat = 70
}

struct PhotoShutterGlyph: View {
    /// 0 hides the ring (the sun is still landing), 1 draws it fully.
    var ringProgress: Double = 1
    var discColor: Color = .white

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(Color.white, lineWidth: PhotoShutterMetrics.ringWidth)
                .rotationEffect(.degrees(-90))
                .frame(width: PhotoShutterMetrics.diameter - PhotoShutterMetrics.ringWidth,
                       height: PhotoShutterMetrics.diameter - PhotoShutterMetrics.ringWidth)
            Circle()
                .fill(discColor)
                .frame(width: PhotoShutterMetrics.disc, height: PhotoShutterMetrics.disc)
        }
        .frame(width: PhotoShutterMetrics.diameter, height: PhotoShutterMetrics.diameter)
    }
}
