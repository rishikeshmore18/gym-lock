import Foundation

extension Comparable {
    /// Keeps a value inside a range, used to guard persisted values that a
    /// future build might widen or narrow, and to bound gestures.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
