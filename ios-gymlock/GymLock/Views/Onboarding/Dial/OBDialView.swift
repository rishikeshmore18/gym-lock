import SwiftUI

/// Draws the dial, one moment at a time, from the numbers in `OBDial`.
struct OBDialView: View {
    let dial: OBDial
    var footHeight: CGFloat

    var body: some View {
        let values = dial.values
        let logo = dial.logoFrame
        let unit = dial.metrics.unit
        Canvas { context, size in
            OBDialPainter(values: values, unit: unit, footHeight: footHeight, logo: logo).draw(&context, size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The drawing itself. Sizes and shares are those of the Alarm page's dial.
nonisolated private struct OBDialPainter {
    let values: [Double]
    let unit: CGFloat
    let footHeight: CGFloat
    let logo: UIImage?

    private func v(_ channel: OBDial.Channel) -> CGFloat { CGFloat(values[channel.rawValue]) }
    private func share(_ channel: OBDial.Channel) -> CGFloat { min(1, max(0, v(channel))) }
    private static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static let coral = OBTone.coral
    private static let gold = Color(red: 249 / 255, green: 199 / 255, blue: 46 / 255)

    /// A colour between its dark-page and light-page value.
    private func tint(_ dark: (CGFloat, CGFloat, CGFloat), _ light: (CGFloat, CGFloat, CGFloat), _ opacity: CGFloat = 1) -> Color {
        let t = share(.light)
        return Color(
            red: Double(Self.mix(dark.0, light.0, t) / 255),
            green: Double(Self.mix(dark.1, light.1, t) / 255),
            blue: Double(Self.mix(dark.2, light.2, t) / 255)
        ).opacity(Double(opacity))
    }

    private var ink: Color { tint((255, 255, 255), (26, 26, 26)) }

    func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: v(.x), y: v(.y))
        if share(.sky) > 0.01 || share(.all) > 0.004 {
            context.drawLayer { layer in
                drawSky(&layer, size, center)
                drawDial(&layer, size, center)
                fadeAtButton(&layer, size)
            }
        }
        drawVisits(&context, center)
        drawLogo(&context, center)
    }

    // MARK: The day outside

    private func drawSky(_ context: inout GraphicsContext, _ size: CGSize, _ center: CGPoint) {
        let sky = share(.sky)
        guard sky > 0.01 else { return }
        let z = v(.z)
        let angle = v(.angle)
        let minute = ((-angle * 4).truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)
        let day = 0.5 - 0.5 * cos(minute / 1440 * 2 * .pi)
        let glow = CGPoint(x: center.x, y: center.y - z * 0.42)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [.white.opacity(Double((0.075 + 0.17 * day) * sky)), .white.opacity(0)]),
                center: glow, startRadius: 0, endRadius: z * 0.52
            )
        )
        let night = sky * min(1, max(0, 1.15 - day * 1.7))
        guard night > 0.01 else { return }
        for star in Self.stars {
            let turn = star.angle + angle * .pi / 180 * 0.45
            let point = CGPoint(x: center.x + cos(turn) * star.distance * z, y: center.y + sin(turn) * star.distance * z)
            guard point.y > 0, point.y < size.height * 0.6, point.x > 0, point.x < size.width else { continue }
            let radius = star.size * 0.085 * unit
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(.white.opacity(Double(star.light * night)))
            )
        }
    }

    private struct Star { var angle, distance, size, light: CGFloat }

    /// The same stars every time.
    private static let stars: [Star] = {
        var seed = 7
        func next() -> CGFloat {
            seed = (seed * 16807) % 2_147_483_647
            return CGFloat(seed) / 2_147_483_647
        }
        return (0..<90).map { _ in
            Star(angle: next() * 6.283, distance: 0.46 + next() * 0.75, size: 0.5 + next() * 1.1, light: 0.25 + next() * 0.75)
        }
    }()

    // MARK: The dial

    private func radians(_ minute: CGFloat) -> CGFloat { (minute / 4 - 90 + v(.angle)) * .pi / 180 }

    private func arc(_ center: CGPoint, _ radius: CGFloat, _ from: CGFloat, _ to: CGFloat) -> Path {
        Path { path in
            path.addArc(center: center, radius: radius, startAngle: .radians(Double(from)), endAngle: .radians(Double(to)), clockwise: false)
        }
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func isInGym(_ minute: CGFloat) -> Bool {
        guard share(.bars) > 0.5, share(.gym) > 0.5 else { return false }
        let since = ((minute - v(.train)).truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)
        return since <= v(.session)
    }

    private func drawDial(_ context: inout GraphicsContext, _ size: CGSize, _ center: CGPoint) {
        let all = share(.all)
        guard all > 0.004 else { return }
        var context = context
        context.opacity *= Double(all)

        let z = v(.z)
        let face = share(.face), bars = share(.bars), numbers = share(.numbers), light = share(.light), gym = share(.gym)
        let groove = 0.41 * z
        let barWidth = 0.18 * z * 0.774
        let faceRadius = 0.308 * z
        let tickOuter = faceRadius - 0.02 * z
        let major = 0.024 * z
        let minor = 0.012 * z
        let tickInner = tickOuter - major

        if face > 0.01 {
            context.stroke(circle(center, groove), with: .color(tint((38, 38, 40), (245, 243, 239), face)), lineWidth: 0.18 * z)
            var raised = context
            if light > 0.6 {
                raised.addFilter(.shadow(color: .black.opacity(Double(0.1 * face * (light - 0.6) * 2.5)), radius: 0.025 * z, y: 0.012 * z))
            }
            raised.fill(circle(center, faceRadius), with: .color(tint((24, 24, 26), (255, 255, 255), face)))
            context.stroke(circle(center, faceRadius), with: .color(tint((52, 52, 54), (232, 232, 232), face)), lineWidth: 1)
        }

        if bars > 0.01, numbers > 0.01, light > 0.01 {
            wash(context, center, tickOuter - minor * 0.5, minor, v(.bed), v(.wake) - v(.bed), tint((255, 255, 255), (0, 0, 0)), bars * numbers * 0.2 * light)
            wash(context, center, tickOuter - minor * 0.5, minor, v(.train), v(.session), Self.coral, bars * numbers * 0.2 * gym * light)
        }

        drawTicks(context, size, center, tickOuter, major, minor, plain: 1 - max(bars, numbers))
        if numbers > 0.01 { drawNumbers(context, size, center, z, tickInner, numbers) }
        if bars > 0.01 {
            bar(context, size, center, groove, barWidth, z, from: v(.bed), length: max(v(.wake) - v(.bed), 1),
                fill: ink, mark: tint((26, 26, 26), (255, 255, 255)), hatch: 0.3, start: .bed, end: .alarm, opacity: bars)
            bar(context, size, center, groove, barWidth, z, from: v(.train), length: v(.session),
                fill: Self.coral, mark: .white, hatch: 0.42, start: .gym, end: .gym, opacity: bars * gym)
        }

        let needle = share(.needle)
        if needle > 0.01 {
            let side = Self.mix(1, -1, share(.fillMode))
            var line = Path()
            line.move(to: CGPoint(x: center.x, y: center.y + side * (tickInner - 2.4 * unit)))
            line.addLine(to: CGPoint(x: center.x, y: center.y + side * (tickInner - 0.7 * unit)))
            context.stroke(line, with: .color(ink.opacity(Double(needle))), style: StrokeStyle(lineWidth: 0.3 * unit, lineCap: .round))
        }
    }

    private func wash(_ context: GraphicsContext, _ center: CGPoint, _ radius: CGFloat, _ minor: CGFloat, _ from: CGFloat, _ length: CGFloat, _ color: Color, _ opacity: CGFloat) {
        guard length > 0, opacity > 0.003 else { return }
        var soft = context
        soft.addFilter(.blur(radius: minor * 0.25))
        soft.stroke(
            arc(center, radius, radians(from), radians(from + length)),
            with: .color(color.opacity(Double(opacity))),
            lineWidth: minor * 0.55
        )
    }

    private func drawTicks(_ context: GraphicsContext, _ size: CGSize, _ center: CGPoint, _ outer: CGFloat, _ major: CGFloat, _ minor: CGFloat, plain: CGFloat) {
        let light = share(.light)
        let progress = v(.progress), fillMode = share(.fillMode), fill = v(.fill)
        for tick in 0..<96 {
            let minute = CGFloat(tick * 15)
            let turn = radians(minute)
            let (c, s) = (cos(turn), sin(turn))
            let isHour = tick % 4 == 0
            let length = isHour ? major : minor
            let start = CGPoint(x: center.x + (outer - length) * c, y: center.y + (outer - length) * s)
            guard start.y > -9, start.y < size.height + 9, start.x > -9, start.x < size.width + 9 else { continue }

            var color = ink
            var opacity: CGFloat = 1
            if isInGym(minute) {
                color = Self.coral
            } else {
                opacity = isHour ? 0.62 : Self.mix(0.2, 0.17, light)
                if plain > 0.01 {
                    let hanging = min(1, max(0, (-62 + progress * 124 - atan2(c, s) * 180 / .pi) / 7 + 0.5))
                    let clockwise = ((atan2(s, c) * 180 / .pi + 90).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
                    let filled = min(1, max(0, (fill * 360 - clockwise) / 5))
                    let lit = Self.mix(hanging, filled, fillMode)
                    opacity = Self.mix(opacity, Self.mix(isHour ? 0.26 : 0.13, isHour ? 1 : 0.62, lit), plain)
                }
            }
            var line = Path()
            line.move(to: start)
            line.addLine(to: CGPoint(x: center.x + outer * c, y: center.y + outer * s))
            context.stroke(
                line,
                with: .color(color.opacity(Double(opacity))),
                style: StrokeStyle(lineWidth: (isHour ? 0.15 : 0.1) * unit * Self.mix(1, 1.25, plain), lineCap: .round)
            )
        }
    }

    private func drawNumbers(_ context: GraphicsContext, _ size: CGSize, _ center: CGPoint, _ z: CGFloat, _ tickInner: CGFloat, _ numbers: CGFloat) {
        for hour in stride(from: 0, to: 24, by: 2) {
            let isMain = hour % 6 == 0
            let fontSize = (isMain ? 0.056 : 0.05) * z
            let minute = CGFloat(hour * 60)
            let turn = radians(minute)
            let inGym = isInGym(minute)
            let text = context.resolve(
                Text(verbatim: "\(hour)")
                    .font(.ob(fontSize, isMain ? 700 : 600))
                    .foregroundStyle((inGym ? Self.coral : ink).opacity(Double(numbers * (inGym || isMain ? 1 : 0.55))))
            )
            // Every number touches the same circle with its own outer corner.
            let half = CGSize(width: text.measure(in: size).width / 2, height: fontSize * 0.36)
            let limit = tickInner - 0.018 * z
            let b = half.width * abs(cos(turn)) + half.height * abs(sin(turn))
            let c = half.width * half.width + half.height * half.height - limit * limit
            let radius = -b + sqrt(max(0, b * b - c))
            let point = CGPoint(x: center.x + radius * cos(turn), y: center.y + radius * sin(turn))
            guard point.y > 0, point.y < size.height + 40 else { continue }
            context.draw(text, at: point, anchor: .center)
        }
        var context = context
        context.opacity *= Double(numbers)
        let inner = 0.152 * z
        var turn = radians(0)
        icon(context, .moon, CGPoint(x: center.x + inner * cos(turn), y: center.y + inner * sin(turn)), 0.056 * z, tint((255, 255, 255), (36, 43, 69)))
        turn = radians(720)
        let sun = CGPoint(x: center.x + inner * cos(turn), y: center.y + inner * sin(turn))
        let radius = 0.016 * z
        context.fill(circle(sun, radius), with: .color(Self.gold))
        var rays = Path()
        for ray in 0..<8 {
            let a = CGFloat(ray) * .pi / 4
            rays.move(to: CGPoint(x: sun.x + cos(a) * radius * 1.6, y: sun.y + sin(a) * radius * 1.6))
            rays.addLine(to: CGPoint(x: sun.x + cos(a) * radius * 2.05, y: sun.y + sin(a) * radius * 2.05))
        }
        context.stroke(rays, with: .color(Self.gold), style: StrokeStyle(lineWidth: 0.007 * z, lineCap: .round))
    }

    private enum Mark { case bed, alarm, gym, moon }

    private static let marks: [Mark: Path] = [
        .bed: OBIcon.bedFill.combined, .alarm: OBIcon.alarmFill.combined,
        .gym: OBIcon.gymFill.combined, .moon: OBIcon.moonFill.combined,
    ]

    private func icon(_ context: GraphicsContext, _ mark: Mark, _ point: CGPoint, _ side: CGFloat, _ color: Color) {
        guard let path = Self.marks[mark] else { return }
        let scale = side / 24
        let place = CGAffineTransform(translationX: point.x - side / 2, y: point.y - side / 2).scaledBy(x: scale, y: scale)
        context.fill(path.applying(place), with: .color(color), style: FillStyle(eoFill: true))
    }

    private func bar(
        _ context: GraphicsContext, _ size: CGSize, _ center: CGPoint, _ groove: CGFloat, _ width: CGFloat, _ z: CGFloat,
        from start: CGFloat, length: CGFloat, fill: Color, mark: Color, hatch: CGFloat, start first: Mark, end last: Mark, opacity: CGFloat
    ) {
        guard opacity > 0.01 else { return }
        var context = context
        context.opacity *= Double(opacity)
        let perPoint = 1440 / (2 * .pi * groove)
        let cap = width / 2 * perPoint
        var from = start + cap
        var run = length - 2 * cap
        // A short workout still shows a whole, round bar.
        if run < cap * 0.28 {
            from = start + length / 2 - cap * 0.14
            run = cap * 0.28
        }
        context.stroke(
            arc(center, groove, radians(from), radians(from + run)),
            with: .color(fill),
            style: StrokeStyle(lineWidth: width, lineCap: .round)
        )
        let hasBothMarks = run > cap * 1.5
        if hasBothMarks {
            let half = width * 0.21
            var lines = Path()
            for minute in stride(from: CGFloat(8), to: length - cap - 8, by: 8) where minute > cap + 8 {
                let turn = radians(start + minute)
                let inner = CGPoint(x: center.x + (groove - half) * cos(turn), y: center.y + (groove - half) * sin(turn))
                guard inner.y < size.height, inner.x > -60, inner.x < size.width + 60 else { continue }
                lines.move(to: inner)
                lines.addLine(to: CGPoint(x: center.x + (groove + half) * cos(turn), y: center.y + (groove + half) * sin(turn)))
            }
            context.stroke(lines, with: .color(mark.opacity(Double(hatch))), style: StrokeStyle(lineWidth: 0.0052 * z, lineCap: .round))
        }
        func stamp(_ minute: CGFloat, _ which: Mark) {
            let turn = radians(minute)
            icon(context, which, CGPoint(x: center.x + groove * cos(turn), y: center.y + groove * sin(turn)), width * 0.6, mark)
        }
        if hasBothMarks {
            stamp(from, first)
            stamp(from + run, last)
        } else {
            stamp(from + run / 2, first)
        }
    }

    /// The big clock sinks away under the button.
    private func fadeAtButton(_ context: inout GraphicsContext, _ size: CGSize) {
        let sky = share(.sky)
        guard sky > 0.01 else { return }
        let top = size.height - footHeight - 6.5 * unit
        context.blendMode = .destinationOut
        context.fill(
            Path(CGRect(x: 0, y: top, width: size.width, height: size.height - top)),
            with: .linearGradient(
                Gradient(colors: [.black.opacity(0), .black.opacity(Double(sky))]),
                startPoint: CGPoint(x: 0, y: top),
                endPoint: CGPoint(x: 0, y: top + 8 * unit)
            )
        )
        context.blendMode = .normal
    }

    // MARK: 66 visits, and the logo

    private func drawVisits(_ context: inout GraphicsContext, _ center: CGPoint) {
        let visits = share(.visits)
        guard visits > 0.01 else { return }
        let radius = 0.288 * v(.z)
        let count = v(.visitCount)
        for index in 0..<66 {
            let turn = (CGFloat(index) / 66 * 360 - 90) * .pi / 180
            let lit = min(1, max(0, count - CGFloat(index)))
            let length = Self.mix(0.9, 1.7, lit) * unit
            var line = Path()
            line.move(to: CGPoint(x: center.x + (radius - length) * cos(turn), y: center.y + (radius - length) * sin(turn)))
            line.addLine(to: CGPoint(x: center.x + radius * cos(turn), y: center.y + radius * sin(turn)))
            context.stroke(
                line,
                with: .color(ink.opacity(Double(visits * Self.mix(0.2, 1, lit)))),
                style: StrokeStyle(lineWidth: 0.26 * unit, lineCap: .round)
            )
        }
    }

    private func drawLogo(_ context: inout GraphicsContext, _ center: CGPoint) {
        let opacity = share(.logo)
        guard opacity > 0.01, let logo else { return }
        let width = v(.logoWidth)
        let height = width * 0.875
        var context = context
        context.opacity *= Double(opacity)
        context.draw(
            Image(uiImage: logo),
            in: CGRect(x: center.x - width / 2, y: center.y - height * 0.52, width: width, height: height)
        )
    }
}
