import SwiftUI

/// Marks drawn in code, in the spirit of notes on a contact sheet.
struct Sticker: Identifiable {
    let id: String
    let title: String
    /// Width divided by height.
    var ratio = 1.0
    /// Line width as a share of the shorter side. Nil means the shape is filled.
    var line: Double?
    var color = "#FF4B2B"
    let draw: (Pencil) -> Void

    static let all = marks + shapes + paper
    static func named(_ id: String) -> Sticker { all.first { $0.id == id } ?? all[0] }

    // Points are written as x, y, x, y… in a unit square with the origin at the top left.

    private static let marks: [Sticker] = [
        Sticker(id: "loop", title: "Loop", line: 0.07) { p in
            p.curve((0...40).flatMap { i -> [Double] in
                let k = Double(i) / 40, t = k * 7.351 - 1.98, r = 0.4 + 0.08 * (k - 0.42)
                return [0.5 + cos(t) * r * 1.05, 0.5 + sin(t) * r]
            })
        },
        Sticker(id: "arrow", title: "Arrow", ratio: 1.5, line: 0.07) { p in
            p.curve([0.04, 0.75, 0.2, 0.35, 0.5, 0.2, 0.75, 0.42, 0.92, 0.62])
            p.curve([0.70, 0.70, 0.93, 0.64, 0.94, 0.30], sharp: true)
        },
        Sticker(id: "underline", title: "Underline", ratio: 4, line: 0.16) { p in p.curve([0.03, 0.45, 0.35, 0.22, 0.75, 0.20, 0.97, 0.30, 0.6, 0.55, 0.25, 0.80, 0.8, 0.72]) },
        Sticker(id: "scribble", title: "Scribble", ratio: 1.8, line: 0.07) { p in
            p.curve([0.04, 0.62, 0.20, 0.02, 0.18, 1.02, 0.36, -0.08, 0.36, 1.10, 0.53, -0.08, 0.54, 1.10, 0.70, -0.06, 0.73, 1.04, 0.86, 0.06, 0.96, 0.70])
        },
        Sticker(id: "cross", title: "Cross", line: 0.07) { p in p.curve([0.12, 0.10, 0.5, 0.48, 0.88, 0.92]); p.curve([0.90, 0.12, 0.5, 0.52, 0.10, 0.86]) },
        Sticker(id: "tick", title: "Tick", ratio: 1.2, line: 0.07) { p in p.curve([0.08, 0.55, 0.36, 0.88, 0.94, 0.10], sharp: true) },
        Sticker(id: "wave", title: "Wave", ratio: 4, line: 0.17, color: "#2E7DA6") { p in
            p.curve((0...24).flatMap { i -> [Double] in let t = Double(i) / 24; return [0.03 + t * 0.94, 0.5 + 0.30 * sin(t * 18.85)] })
        },
        Sticker(id: "corners", title: "Corners", line: 0.03, color: "#1A1A1A") { p in
            p.curve([0.19, 0.03, 0.03, 0.03, 0.03, 0.19], sharp: true); p.curve([0.81, 0.03, 0.97, 0.03, 0.97, 0.19], sharp: true)
            p.curve([0.81, 0.97, 0.97, 0.97, 0.97, 0.81], sharp: true); p.curve([0.19, 0.97, 0.03, 0.97, 0.03, 0.81], sharp: true)
        },
        Sticker(id: "brackets", title: "Brackets", ratio: 1.6, line: 0.05, color: "#1A1A1A") { p in
            p.curve([0.16, 0.05, 0.04, 0.05, 0.04, 0.95, 0.16, 0.95], sharp: true); p.curve([0.84, 0.05, 0.96, 0.05, 0.96, 0.95, 0.84, 0.95], sharp: true)
        },
    ]

    private static let shapes: [Sticker] = [
        Sticker(id: "star", title: "Star", color: "#F2B134") { p in p.points(5, outer: 0.49, inner: 0.21, y: 0.52) },
        Sticker(id: "spark", title: "Spark", color: "#FFFFFF") { p in p.spark(0.42, 0.58, 0.40); p.spark(0.82, 0.22, 0.17) },
        Sticker(id: "heart", title: "Heart", color: "#D3566C") { p in
            p.shape((0..<60).flatMap { i -> [Double] in
                let t = Double(i) / 60 * 2 * Double.pi, s = sin(t)
                let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
                return [0.5 + 0.464 * s * s * s, 0.46 - 0.029 * y]
            })
        },
        Sticker(id: "burst", title: "Burst") { p in p.points(16, outer: 0.49, inner: 0.36) },
        Sticker(id: "daisy", title: "Daisy", color: "#FFFFFF") { p in
            for i in 0..<9 { let a = Double(i) * 0.698; p.oval(0.5 + cos(a) * 0.29, 0.5 + sin(a) * 0.29, 0.20, 0.105, turn: a) }
            p.color = "#F2B134"; p.oval(0.5, 0.5, 0.135, 0.135)
        },
        Sticker(id: "smile", title: "Smile", color: "#F6D44A") { p in
            p.oval(0.5, 0.5, 0.48, 0.48); p.color = "#1A1A1A"; p.oval(0.36, 0.40, 0.045, 0.075); p.oval(0.64, 0.40, 0.045, 0.075)
            p.width = 0.05; p.curve([0.27, 0.60, 0.38, 0.75, 0.62, 0.75, 0.73, 0.60])
        },
        Sticker(id: "bolt", title: "Bolt", ratio: 0.7, color: "#F2B134") { p in p.shape([0.62, 0.02, 0.08, 0.56, 0.46, 0.56, 0.32, 0.98, 0.94, 0.38, 0.54, 0.38]) },
        Sticker(id: "bow", title: "Bow", ratio: 1.35, color: "#C9405A") { p in
            p.blob([0.5, 0.36, 0.72, 0.05, 0.97, 0.10, 0.94, 0.52, 0.70, 0.50]); p.blob([0.5, 0.42, 0.62, 0.60, 0.82, 0.97, 0.68, 0.93, 0.55, 0.68])
            p.blob([0.5, 0.36, 0.28, 0.05, 0.03, 0.10, 0.06, 0.52, 0.30, 0.50]); p.blob([0.5, 0.42, 0.38, 0.60, 0.18, 0.97, 0.32, 0.93, 0.45, 0.68])
            p.color = "#8E2440"; p.oval(0.5, 0.38, 0.075, 0.105)
        },
    ]

    private static let paper: [Sticker] = [
        Sticker(id: "tape", title: "Tape", ratio: 3.4, color: "#E9DDBE") { p in
            var edge = [0.02, 0.06, 0.98, 0.02]
            for i in 0...6 { edge += [i.isMultiple(of: 2) ? 0.98 : 0.998, 0.04 + Double(i) * 0.155] }
            for i in 0...6 { edge += [i.isMultiple(of: 2) ? 0.02 : 0.002, 0.96 - Double(i) * 0.15] }
            p.alpha = 0.78; p.shape(edge)
        },
        Sticker(id: "quote", title: "Quote", ratio: 1.3, color: "#1A1A1A") { p in
            p.width = 0.14
            p.oval(0.24, 0.66, 0.20, 0.26); p.curve([0.11, 0.62, 0.14, 0.28, 0.36, 0.10]); p.oval(0.74, 0.66, 0.20, 0.26); p.curve([0.61, 0.62, 0.64, 0.28, 0.86, 0.10])
        },
        Sticker(id: "strip", title: "Strip", ratio: 6, color: "#1A1A1A") { p in p.shape([0, 0, 1, 0, 1, 1, 0, 1]) },
        Sticker(id: "sprockets", title: "Sprockets", ratio: 16, color: "#1A1A1A") { p in p.holes() },
        Sticker(id: "barcode", title: "Barcode", ratio: 1.8, color: "#1A1A1A") { p in
            let bars = [0.012, 0.03, 0.018, 0.04, 0.012, 0.024], gaps = [0.016, 0.012, 0.028, 0.014]
            var x = 0.03, i = 0
            while x < 0.95 { let right = x + bars[i % 6]; p.shape([x, 0.05, right, 0.05, right, 0.95, x, 0.95]); x = right + gaps[i % 4]; i += 1 }
        },
    ]
}

struct StickerView: View {
    let name: String
    var color: String?

    var body: some View {
        let s = Sticker.named(name)
        Canvas { ctx, size in s.draw(Pencil(ctx, size: size, color: color ?? s.color, width: s.line ?? 0.07)) }
    }
}

/// Draws in unit coordinates.
final class Pencil {
    private let ctx: GraphicsContext
    private let size: CGSize
    var color: String
    var width: Double
    var alpha = 1.0

    init(_ ctx: GraphicsContext, size: CGSize, color: String, width: Double) { self.ctx = ctx; self.size = size; self.color = color; self.width = width }

    private var ink: GraphicsContext.Shading { .color(Color(hex: color).opacity(alpha)) }
    private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
    private func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
    private func pairs(_ v: [Double]) -> [CGPoint] { stride(from: 0, to: v.count - 1, by: 2).map { at(v[$0], v[$0 + 1]) } }

    func curve(_ points: [Double], sharp: Bool = false) {
        let q = pairs(points)
        var p = Path(); p.move(to: q[0])
        if sharp || q.count < 3 { q.dropFirst().forEach { p.addLine(to: $0) } } else {
            for i in 1..<q.count - 1 { p.addQuadCurve(to: i == q.count - 2 ? q[i + 1] : mid(q[i], q[i + 1]), control: q[i]) }
        }
        ctx.stroke(p, with: ink, style: StrokeStyle(lineWidth: width * min(size.width, size.height), lineCap: .round, lineJoin: .round))
    }

    func shape(_ points: [Double]) { var p = Path(); p.addLines(pairs(points)); p.closeSubpath(); ctx.fill(p, with: ink) }

    /// A closed, rounded outline.
    func blob(_ points: [Double]) {
        let q = pairs(points), n = q.count
        var p = Path(); p.move(to: mid(q[n - 1], q[0]))
        for i in 0..<n { p.addQuadCurve(to: mid(q[i], q[(i + 1) % n]), control: q[i]) }
        ctx.fill(p, with: ink)
    }

    func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, turn: Double = 0) {
        let c = at(x, y), p = Path(ellipseIn: CGRect(x: -rx * size.width, y: -ry * size.height, width: rx * 2 * size.width, height: ry * 2 * size.height))
        ctx.fill(p.applying(CGAffineTransform(rotationAngle: turn).concatenating(.init(translationX: c.x, y: c.y))), with: ink)
    }

    /// Film perforations at their real spacing, however long the strip is.
    func holes() {
        let step = size.height * 1.9, w = size.height * 0.95
        var p = Path()
        for x in stride(from: (step - w) / 2, to: size.width, by: step) { p.addRoundedRect(in: CGRect(x: x, y: 0, width: w, height: size.height), cornerSize: CGSize(width: w * 0.2, height: w * 0.2)) }
        ctx.fill(p, with: ink)
    }

    /// A star with straight sides.
    func points(_ n: Int, outer: Double, inner: Double, y: Double = 0.5) {
        shape((0..<n * 2).flatMap { i -> [Double] in
            let r = i.isMultiple(of: 2) ? outer : inner, a = Double(i) * Double.pi / Double(n) - Double.pi / 2
            return [0.5 + cos(a) * r, y + sin(a) * r]
        })
    }

    /// A glint: four points joined by curves that bend in toward the middle.
    func spark(_ x: Double, _ y: Double, _ r: Double) {
        let tips = [at(x, y - r), at(x + r * 0.72, y), at(x, y + r), at(x - r * 0.72, y)], c = at(x, y)
        var p = Path(); p.move(to: tips[0])
        for i in 0..<4 {
            let next = tips[(i + 1) % 4], m = mid(tips[i], next)
            p.addQuadCurve(to: next, control: CGPoint(x: m.x + (c.x - m.x) * 0.8, y: m.y + (c.y - m.y) * 0.8))
        }
        ctx.fill(p, with: ink)
    }
}
