import Foundation
import Vision

/// The user's own gym, remembered as image fingerprints (Rishi, 2026-12-01).
///
/// When GPS never saw the gym area, a photo of gym gear alone could be taken at home. So a
/// photo that passed while iOS *did* see the phone in the gym area is kept as a fingerprint,
/// and later photos without that proof must match one. Only the fingerprint (a list of numbers
/// from Vision) is stored, never the photo. Everything stays on the device.
enum GymPhotoReference {
    /// Fingerprints kept per gym: the newest few, so a changed corner of the gym still matches.
    private static let keep = 3
    /// Largest Vision feature-print distance that still counts as the same place. Same-scene
    /// shots usually land well under this and unrelated rooms well over it. Not yet tuned on
    /// real gyms: adjust after testing.
    private static let matchDistance: Float = 0.7

    /// True when at least one fingerprint is saved for this gym.
    static func hasReference(gymID: UUID) -> Bool {
        #if DEBUG
        if let saved = TripSimulation.shared.gpsCase?.savedGymPhoto { return saved }
        #endif
        return FileManager.default.fileExists(atPath: fileURL(gymID: gymID).path)
    }

    /// Saves a fingerprint of a photo that passed inside the gym area.
    static func save(imageData: Data, gymID: UUID) async {
        #if DEBUG
        // Tests never write to the user's real saved gym photos.
        if TripSimulation.shared.gpsCase != nil { return }
        #endif
        let url = fileURL(gymID: gymID)
        let keep = Self.keep
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // Vision is CPU-heavy: never on the main actor, where the trip page animates.
            DispatchQueue.global(qos: .utility).async {
                defer { continuation.resume() }
                guard let print = featurePrint(of: imageData) else { return }
                var prints = load(url: url)
                prints.append(print)
                if prints.count > keep { prints.removeFirst(prints.count - keep) }
                store(prints, url: url)
            }
        }
    }

    /// True when the photo looks like the same place as a saved fingerprint.
    static func matches(imageData: Data, gymID: UUID) async -> Bool {
        #if DEBUG
        // The "gym photo saved" test has no real fingerprint: any photo stands in for a match.
        if TripSimulation.shared.gpsCase?.savedGymPhoto == true { return true }
        #endif
        let url = fileURL(gymID: gymID)
        let limit = Self.matchDistance
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let print = featurePrint(of: imageData) else {
                    continuation.resume(returning: false)
                    return
                }
                let matched = load(url: url).contains { reference in
                    var distance: Float = 0
                    guard (try? print.computeDistance(&distance, to: reference)) != nil else { return false }
                    return distance <= limit
                }
                continuation.resume(returning: matched)
            }
        }
    }

    // MARK: - Private

    private nonisolated static func featurePrint(of imageData: Data) -> VNFeaturePrintObservation? {
        let handler = VNImageRequestHandler(data: imageData, options: [:])
        let request = VNGenerateImageFeaturePrintRequest()
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.first
    }

    private nonisolated static func load(url: URL) -> [VNFeaturePrintObservation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? NSKeyedUnarchiver.unarchivedArrayOfObjects(
            ofClass: VNFeaturePrintObservation.self,
            from: data
        )) ?? []
    }

    private nonisolated static func store(_ prints: [VNFeaturePrintObservation], url: URL) {
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: prints as NSArray,
            requiringSecureCoding: true
        ) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private nonisolated static func fileURL(gymID: UUID) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("GymPhotoPrints", isDirectory: true)
            .appendingPathComponent("\(gymID.uuidString).print")
    }
}
