import SwiftUI

enum Ink {
    static let base = Color(red: 0.065, green: 0.056, blue: 0.125)
    static let bezel = Color(red: 0.14, green: 0.124, blue: 0.235)
    static let violet = Color(red: 0.77, green: 0.69, blue: 1)
    static let reading = Color(red: 1, green: 0.71, blue: 0.36)
    static let live = Color(red: 0.43, green: 0.92, blue: 0.81)
    static let muted = Color(red: 0.78, green: 0.76, blue: 0.86)
    static let stop = Color(red: 1, green: 0.59, blue: 0.58)
}

// Clockwise angles increase from the top of the glass. Only the outer scale,
// readings and sweep rotate. The fixed pointer always faces away from you.
struct Dial: View {
    let heading: Double
    let markers: [Double]
    let sweep: Sweep?
    let first: Double?
    let upright: Bool
    let level: Double?
    let description: String
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) * 0.475
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let drawing = Scale(center: c, radius: r)
            drawing.face(&context, heading: heading, sweep: sweep, differentiate: differentiate)
            if let first, markers.count == 2 {
                drawing.targets(&context, start: wrap(first - heading))
            }
            for angle in markers {
                drawing.sector(&context, at: angle, single: markers.count == 1)
            }
            drawing.compass(&context, level: level)
        }
        .aspectRatio(1, contentMode: .fit)
        .opacity(upright ? 1 : 0.4)
        .overlay {
            if !upright {
                Image(systemName: "iphone")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(Ink.reading)
                    .frame(width: 76, height: 76)
                    .background(Ink.bezel, in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound compass")
        .accessibilityValue(upright ? description : "Tilted. Hold the phone upright.")
    }

    private struct Scale {
        let center: CGPoint
        let radius: CGFloat

        func point(_ angle: Double, _ fraction: Double) -> CGPoint {
            let theta = angle * .pi / 180
            return CGPoint(x: center.x + sin(theta) * radius * fraction,
                           y: center.y - cos(theta) * radius * fraction)
        }

        func circle(_ fraction: Double, at position: CGPoint? = nil) -> Path {
            let c = position ?? center
            let r = fraction * radius
            return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }

        func arc(_ angle: Double, width: Double, at position: Double) -> Path {
            var path = Path()
            path.addArc(center: center, radius: radius * position,
                        startAngle: .degrees(angle - 90 - width / 2),
                        endAngle: .degrees(angle - 90 + width / 2), clockwise: false)
            return path
        }

        func line(_ a: CGPoint, _ b: CGPoint) -> Path {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            return path
        }

        func face(_ ctx: inout GraphicsContext, heading: Double, sweep: Sweep?, differentiate: Bool) {
            let glass = Gradient(colors: [Color(red: 0.25, green: 0.19, blue: 0.42),
                                          Color(red: 0.12, green: 0.10, blue: 0.215), Ink.base])
            ctx.fill(circle(1), with: .radialGradient(glass, center: center, startRadius: 0, endRadius: radius))
            ctx.stroke(circle(1.004), with: .color(Ink.violet.opacity(0.38)), lineWidth: 1)
            ctx.stroke(circle(0.837), with: .color(Ink.violet.opacity(0.3)), lineWidth: 1)
            ctx.stroke(circle(0.49), with: .color(Ink.violet.opacity(0.23)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            for i in 0..<8 {
                let angle = Double(i * 45)
                let color = Ink.violet.opacity(i.isMultiple(of: 2) ? 0.24 : 0.13)
                ctx.stroke(line(point(angle, 0.24), point(angle, 0.83)), with: .color(color), lineWidth: 1)
            }
            for i in 0..<120 {
                let angle = Double(i * 3) - heading
                let major = i.isMultiple(of: 10)
                let medium = i.isMultiple(of: 5)
                let inner = major ? 0.868 : medium ? 0.91 : 0.94
                let color = major ? Ink.violet : Ink.violet.opacity(medium ? 0.65 : 0.34)
                let stroke = StrokeStyle(lineWidth: major ? 2.5 : 1, lineCap: .round)
                ctx.stroke(line(point(angle, inner), point(angle, 0.973)), with: .color(color), style: stroke)
            }
            if let sweep {
                let progress = sweep.progress
                let floor = sweep.levels.compactMap { $0 }.min() ?? -80
                for i in 0..<Sweep.count {
                    let angle = Double(i * 30) - heading
                    let rail = arc(angle, width: 26, at: 0.80)
                    ctx.stroke(rail, with: .color(Ink.violet.opacity(0.22)), lineWidth: radius * 0.044)
                    if let level = sweep.levels[i] {
                        let height = 0.05 + min(0.23, max(0, level - floor) / 65)
                        let track = arc(angle, width: 26, at: 0.82 - height / 2)
                        ctx.stroke(track, with: .color(Ink.live.opacity(0.32)), lineWidth: height * radius)
                        ctx.stroke(rail, with: .color(Ink.live), lineWidth: radius * 0.04)
                        ctx.fill(circle(differentiate ? 0.026 : 0.017, at: point(angle, 0.88)), with: .color(.white))
                    } else if progress[i] > 0 {
                        let width = 26 * progress[i]
                        ctx.stroke(arc(angle, width: width, at: 0.8), with: .color(Ink.violet),
                                   lineWidth: radius * 0.04)
                    }
                }
            }
        }

        func targets(_ ctx: inout GraphicsContext, start: Double) {
            for angle in [start - 90, start + 90] {
                let guide = arc(angle, width: 62, at: 1.025)
                ctx.stroke(guide, with: .color(Ink.violet),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 5]))
            }
        }

        func sector(_ ctx: inout GraphicsContext, at angle: Double, single: Bool) {
            let width = single ? 46.0 : 34.0
            var path = Path()
            path.move(to: center)
            path.addArc(center: center, radius: radius * 0.844,
                        startAngle: .degrees(angle - 90 - width / 2),
                        endAngle: .degrees(angle - 90 + width / 2), clockwise: false)
            path.closeSubpath()
            let beam = Gradient(colors: [Ink.reading.opacity(0.06), Ink.reading.opacity(single ? 0.54 : 0.34)])
            ctx.fill(path, with: .radialGradient(beam, center: center, startRadius: 0, endRadius: radius * 0.85))
            ctx.stroke(arc(angle, width: width, at: 0.841), with: .color(Ink.reading),
                       style: StrokeStyle(lineWidth: radius * 0.048, lineCap: .round))
            ctx.stroke(line(point(angle, 0.26), point(angle, 0.84)), with: .color(Ink.reading),
                       style: StrokeStyle(lineWidth: 1.5, dash: single ? [] : [3, 4]))
            let marker = point(angle, 0.845)
            ctx.fill(circle(0.047, at: marker), with: .color(Ink.base))
            ctx.stroke(circle(0.038, at: marker), with: .color(Ink.reading), lineWidth: 2)
            if single { ctx.fill(circle(0.024, at: marker), with: .color(Ink.reading)) }
        }

        func compass(_ ctx: inout GraphicsContext, level: Double?) {
            for (name, angle) in [("AHEAD", 0.0), ("R", 90.0), ("BEHIND", 180.0), ("L", 270.0)] {
                let pos = point(angle, 0.635)
                let text = Text(name).font(.system(size: radius * 0.084, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                let resolved = ctx.resolve(text)
                let size = resolved.measure(in: CGSize(width: radius, height: radius))
                let box = CGRect(x: pos.x - size.width / 2 - 5, y: pos.y - size.height / 2 - 2,
                                 width: size.width + 10, height: size.height + 4)
                ctx.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(Ink.base.opacity(0.86)))
                ctx.draw(resolved, at: pos)
            }
            let accent = level == nil ? Ink.violet : Ink.live
            ctx.fill(circle(0.255), with: .color(Ink.base))
            ctx.stroke(circle(0.255), with: .color(accent.opacity(0.75)), lineWidth: 1.5)
            let scale = min(1, max(0, ((level ?? -32) + 75) / 65))
            for (i, h) in [0.04, 0.10, 0.16, 0.08, 0.13, 0.066, 0.025].enumerated() {
                let x = center.x + Double(i - 3) * radius * 0.048
                let height = radius * (h * scale + 0.018)
                let stroke = line(.init(x: x, y: center.y - height), .init(x: x, y: center.y + height))
                ctx.stroke(stroke, with: .color(accent), style: StrokeStyle(lineWidth: radius * 0.023, lineCap: .round))
            }
            var arrow = Path()
            arrow.move(to: point(0, 0.465))
            arrow.addLine(to: point(16, 0.312))
            arrow.addLine(to: point(0, 0.347))
            arrow.addLine(to: point(-16, 0.312))
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(.white))
        }
    }
}

struct LevelTrace: View {
    let history: [Double]
    let threshold: Double?

    var body: some View {
        Canvas { context, size in
            func y(_ level: Double) -> CGFloat {
                size.height * min(1, max(0, -level / 85))
            }
            let step = size.width / 48
            for i in 0..<48 {
                let index = i - (48 - history.count)
                let level = index < 0 ? -100 : history[index]
                let height = max(2, size.height - y(level))
                let bar = CGRect(x: (Double(i) + 0.1) * step, y: size.height - height, width: step * 0.66, height: height)
                let color = index < 0 ? Ink.muted.opacity(0.25) : (level > (threshold ?? -2) ? Ink.reading : Ink.live)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(color))
            }
            if let threshold {
                var line = Path()
                line.move(to: .init(x: 0, y: y(threshold)))
                line.addLine(to: .init(x: size.width, y: y(threshold)))
                context.stroke(line, with: .color(.white.opacity(0.85)), style: .init(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(height: 30)
        .accessibilityHidden(true)
    }
}
