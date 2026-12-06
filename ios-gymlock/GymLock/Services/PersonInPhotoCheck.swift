import Foundation
import ImageIO
import Vision

/// The home workout photo step's check: is there a person in the photo (FLOW, Flow 4)?
///
/// On-device only, with Apple's Vision framework, so the photo never leaves the phone. It answers
/// "somebody is there", never who. A selfie is the normal case after a workout, so a face counts as
/// well as a body or a body pose (a mirror photo, a cropped torso).
///
/// Forgiving on purpose: a sweaty, badly lit photo is the normal case, and a false "no person" costs a
/// tired user another try.
nonisolated enum PersonInPhotoCheck {
    /// Minimum confidence for a body or face rectangle.
    private static let threshold: Float = 0.3

    static func containsPerson(_ imageData: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            // Vision is CPU-heavy and must stay off the main actor, where the photo step animates.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: detect(imageData))
            }
        }
    }

    private static func detect(_ imageData: Data) -> Bool {
        let orientation = Self.orientation(of: imageData)
        let handler = VNImageRequestHandler(data: imageData, orientation: orientation, options: [:])

        let bodies = VNDetectHumanRectanglesRequest()
        bodies.upperBodyOnly = false
        let faces = VNDetectFaceRectanglesRequest()
        let pose = VNDetectHumanBodyPoseRequest()

        do {
            try handler.perform([bodies, faces, pose])
        } catch {
            return false
        }

        let hasBody = (bodies.results ?? []).contains { $0.confidence >= threshold }
        let hasFace = (faces.results ?? []).contains { $0.confidence >= threshold }
        let hasPose = !(pose.results ?? []).isEmpty
        return hasBody || hasFace || hasPose
    }

    /// The EXIF orientation of camera data, so a portrait photo is read upright.
    private static func orientation(of data: Data) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = properties[kCGImagePropertyOrientation] as? UInt32,
              let orientation = CGImagePropertyOrientation(rawValue: raw)
        else { return .up }
        return orientation
    }
}
