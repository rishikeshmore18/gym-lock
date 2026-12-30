import SwiftUI

/// Reads the path strings of the approved prototype, so the artwork is the
/// same outline and not a redrawing of it.
///
/// Supports what those strings use: M L H V C S Q A Z, absolute and relative.
nonisolated enum OBSVGPath {
    static func path(_ data: String) -> Path {
        var path = Path()
        var scanner = Scanner(data)
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var command: Character = "M"

        while let next = scanner.nextCommand(after: command) {
            command = next
            let relative = command.isLowercase
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }

            switch command.uppercased() {
            case "M":
                guard let x = scanner.number(), let y = scanner.number() else { return path }
                current = point(x, y)
                start = current
                path.move(to: current)
                lastControl = nil
                // More pairs after a move are lines.
                command = relative ? "l" : "L"
            case "L":
                guard let x = scanner.number(), let y = scanner.number() else { return path }
                current = point(x, y)
                path.addLine(to: current)
                lastControl = nil
            case "H":
                guard let x = scanner.number() else { return path }
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
                lastControl = nil
            case "V":
                guard let y = scanner.number() else { return path }
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
                lastControl = nil
            case "C":
                guard let x1 = scanner.number(), let y1 = scanner.number(),
                      let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return path }
                let first = point(x1, y1)
                let second = point(x2, y2)
                let end = point(x, y)
                path.addCurve(to: end, control1: first, control2: second)
                current = end
                lastControl = second
            case "S":
                guard let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return path }
                let first = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let second = point(x2, y2)
                let end = point(x, y)
                path.addCurve(to: end, control1: first, control2: second)
                current = end
                lastControl = second
            case "Q":
                guard let x1 = scanner.number(), let y1 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return path }
                let control = point(x1, y1)
                let end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                current = end
                lastControl = nil
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(),
                      let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return path }
                let end = point(x, y)
                addArc(to: &path, from: current, to: end, rx: abs(rx), ry: abs(ry),
                       rotation: rotation, large: large, sweep: sweep)
                current = end
                lastControl = nil
            case "Z":
                path.closeSubpath()
                current = start
                lastControl = nil
            default:
                return path
            }
        }
        return path
    }

    /// The endpoint form of an SVG arc, turned into short cubic curves
    /// (SVG 1.1, appendix F.6).
    private static func addArc(
        to path: inout Path,
        from p0: CGPoint,
        to p1: CGPoint,
        rx radiusX: CGFloat,
        ry radiusY: CGFloat,
        rotation: CGFloat,
        large: Bool,
        sweep: Bool
    ) {
        guard p0 != p1 else { return }
        guard radiusX > 0, radiusY > 0 else {
            path.addLine(to: p1)
            return
        }

        var rx = radiusX
        var ry = radiusY
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2
        let dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy

        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }

        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = denominator > 0 ? max(0, numerator / denominator).squareRoot() : 0
        if large == sweep { factor = -factor }
        let cxp = factor * rx * y1 / ry
        let cyp = -factor * ry * x1 / rx
        let centre = CGPoint(
            x: cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2,
            y: sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2
        )

        let begin = atan2((y1 - cyp) / ry, (x1 - cxp) / rx)
        let finish = atan2((-y1 - cyp) / ry, (-x1 - cxp) / rx)
        var delta = finish - begin
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }

        let steps = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(steps)
        let k = 4 / 3 * tan(step / 4)

        func onArc(_ angle: CGFloat) -> CGPoint {
            CGPoint(
                x: centre.x + rx * cos(angle) * cosPhi - ry * sin(angle) * sinPhi,
                y: centre.y + rx * cos(angle) * sinPhi + ry * sin(angle) * cosPhi
            )
        }
        func slope(_ angle: CGFloat) -> CGPoint {
            CGPoint(
                x: -rx * sin(angle) * cosPhi - ry * cos(angle) * sinPhi,
                y: -rx * sin(angle) * sinPhi + ry * cos(angle) * cosPhi
            )
        }

        for index in 0..<steps {
            let a = begin + CGFloat(index) * step
            let b = a + step
            let from = onArc(a)
            let to = index == steps - 1 ? p1 : onArc(b)
            let s0 = slope(a)
            let s1 = slope(b)
            path.addCurve(
                to: to,
                control1: CGPoint(x: from.x + k * s0.x, y: from.y + k * s0.y),
                control2: CGPoint(x: to.x - k * s1.x, y: to.y - k * s1.y)
            )
        }
    }

    /// Reads numbers and flags, including the packed form ("0-9.5.4").
    nonisolated private struct Scanner {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) { characters = Array(text) }

        private mutating func skipSeparators() {
            while index < characters.count, characters[index] == " " || characters[index] == "," || characters[index] == "\n" {
                index += 1
            }
        }

        /// The next command letter, or the running one when numbers follow.
        mutating func nextCommand(after previous: Character) -> Character? {
            skipSeparators()
            guard index < characters.count else { return nil }
            let character = characters[index]
            if character.isLetter {
                index += 1
                return character
            }
            // A number straight after a close is not valid data.
            return previous.uppercased() == "Z" ? nil : previous
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            var text = ""
            var hasPoint = false
            while index < characters.count {
                let character = characters[index]
                if character == "-" || character == "+" {
                    if !text.isEmpty { break }
                } else if character == "." {
                    if hasPoint { break }
                    hasPoint = true
                } else if !character.isNumber {
                    break
                }
                text.append(character)
                index += 1
            }
            return Double(text).map { CGFloat($0) }
        }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < characters.count else { return nil }
            let character = characters[index]
            guard character == "0" || character == "1" else { return nil }
            index += 1
            return character == "1"
        }
    }
}
