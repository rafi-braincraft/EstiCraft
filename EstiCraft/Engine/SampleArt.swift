import CoreImage
import UIKit

/// Pictures drawn in code. They stand in for photos in templates, look previews and tests, so the
/// app ships without a single stock photo.
nonisolated enum SampleArt: String, CaseIterable, Sendable {
    case dunes, coast, still, city, bloom, portrait

    private struct Key: Hashable { var art: SampleArt; var w: Int; var h: Int }
    private static let cache = Locked<[Key: CGImage]>([:])

    static func at(_ index: Int) -> SampleArt { allCases[((index % allCases.count) + allCases.count) % allCases.count] }

    func image(_ size: CGSize) -> CGImage {
        let key = Key(art: self, w: Int(size.width), h: Int(size.height))
        if let hit = Self.cache.withLock({ $0[key] }) { return hit }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let raw = UIGraphicsImageRenderer(size: size, format: format).image { draw(Pen(ctx: $0.cgContext, w: size.width, h: size.height)) }
        let base = CIImage(cgImage: raw.cgImage!)
        let grain = Kernel.grain.apply(extent: base.extent, arguments: [base.soft(base.unit * 0.5), CIVector(x: 0.10, y: 1.1, z: 2, w: 0.3)])!
        let made = Renderer.cgImage(grain, colorSpace: Renderer.srgb) ?? raw.cgImage!
        Self.cache.withLock { if $0.count > 60 { $0.removeAll() }; $0[key] = made }
        return made
    }

    /// Outline of the painted person, in place of the mask Vision finds in a real photo.
    static func portraitMask(_ size: CGSize) -> CIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let u = min(size.width, size.height * 0.8), c = CGPoint(x: size.width / 2, y: size.height * 0.44)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size)); UIColor.white.setFill()
            let hair: [(Double, Double)] = [(-0.02, -0.40), (0.26, -0.34), (0.30, -0.05), (0.29, 0.25), (0.20, 0.40), (-0.20, 0.40), (-0.29, 0.25), (-0.30, -0.05), (-0.26, -0.34)]
            let p = hair.map { CGPoint(x: c.x + $0.0 * u, y: c.y + $0.1 * u) }, head = UIBezierPath()
            func mid(_ i: Int) -> CGPoint { let a = p[i % 9], b = p[(i + 1) % 9]; return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
            head.move(to: mid(0)); for i in 1...9 { head.addQuadCurve(to: mid(i), controlPoint: p[i % 9]) }; head.fill()
            UIBezierPath(ovalIn: CGRect(x: c.x - u * 0.25, y: c.y - u * 0.405, width: u * 0.5, height: u * 0.3)).fill()
            let b = UIBezierPath(); b.move(to: CGPoint(x: c.x - u * 0.7, y: size.height)); b.addLine(to: CGPoint(x: c.x - u * 0.62, y: c.y + u * 0.60))
            b.addQuadCurve(to: CGPoint(x: c.x - u * 0.10, y: c.y + u * 0.40), controlPoint: CGPoint(x: c.x - u * 0.3, y: c.y + u * 0.48)); b.addLine(to: CGPoint(x: c.x + u * 0.10, y: c.y + u * 0.40))
            b.addQuadCurve(to: CGPoint(x: c.x + u * 0.62, y: c.y + u * 0.60), controlPoint: CGPoint(x: c.x + u * 0.3, y: c.y + u * 0.48)); b.addLine(to: CGPoint(x: c.x + u * 0.7, y: size.height)); b.close(); b.fill()
        }
        return CIImage(cgImage: image.cgImage!, options: [.colorSpace: NSNull()]).soft(2)
    }

    private func draw(_ p: Pen) {
        switch self {
        case .dunes: Self.dunes(p)
        case .coast: Self.coast(p)
        case .still: Self.still(p)
        case .city: Self.city(p)
        case .bloom: Self.bloom(p)
        case .portrait: Self.portrait(p)
        }
    }

    // MARK: Scenes

    private static func dunes(_ p: Pen) {
        p.linear(p.all, ["#4F7FB5", "#9FB3C4", "#F0C9A2", "#F8D7A8"], [0, 0.26, 0.46, 0.56])
        let sun = p.at(0.70, 0.36)
        p.glow(sun, p.s * 0.55, "#FFE9B8", 0.9); p.disc(sun, p.s * 0.045, "#FFFBEA")
        let layers: [(y: Double, amp: Double, phase: Double, lit: String, dark: String)] = [
            (0.50, 0.025, 0.4, "#E3B68C", "#B98B75"), (0.57, 0.045, 2.1, "#E0A671", "#9C6A58"),
            (0.68, 0.075, 4.2, "#D99556", "#7F4C40"), (0.86, 0.095, 1.2, "#CD8242", "#5E332E"),
        ]
        for (i, l) in layers.enumerated() {
            func y(_ x: Double) -> Double { l.y + l.amp * (sin(x * 3.1 + l.phase) + 0.35 * sin(x * 7.3 + l.phase * 2)) }
            let body = p.path((0...60).map { (Double($0) / 60, y(Double($0) / 60)) } + [(1, 1.05), (0, 1.05)])
            p.clip(body) { p.linear(CGRect(x: 0, y: p.h * (l.y - 0.12), width: p.w, height: p.h * 0.5), [l.lit, l.lit, l.dark], [0, 0.35, 1]) }
            let peak = (0...60).min { y(Double($0) / 60) < y(Double($1) / 60) }.map { Double($0) / 60 } ?? 0.5
            let shade = (0...30).map { k -> (Double, Double) in let t = Double(k) / 30; return (peak + 0.05 * sin(t * 5) + t * 0.16 - 0.02, y(peak) + t * 0.42) }
            p.clip(body) { p.fill(p.path(shade + [(-0.1, 1.3), (-0.1, l.y - 0.2)]), l.dark, 0.62) }
            if i == 3 { for k in 0..<26 { p.stroke((0...40).map { x in (Double(x) / 40, 0.86 + Double(k) * 0.011 + 0.008 * sin(Double(x) * 0.55 + Double(k) * 0.7)) }, "#3E1F1C", 0.10, 0.0022) } }
        }
        let foot = p.at(0.36, 0.665), u = p.s
        p.ctx.saveGState(); p.ctx.translateBy(x: foot.x, y: foot.y)
        p.fill(CGPath(ellipseIn: CGRect(x: -u * 0.12, y: -u * 0.004, width: u * 0.12, height: u * 0.012), transform: nil), "#2A1714", 0.5)
        p.fill(CGPath(roundedRect: CGRect(x: -u * 0.008, y: -u * 0.047, width: u * 0.016, height: u * 0.05), cornerWidth: u * 0.007, cornerHeight: u * 0.007, transform: nil), "#2B2226")
        p.fill(CGPath(ellipseIn: CGRect(x: -u * 0.0065, y: -u * 0.061, width: u * 0.013, height: u * 0.014), transform: nil), "#2B2226")
        p.ctx.restoreGState()
    }

    private static func coast(_ p: Pen) {
        var rng = Seeded(11)
        p.linear(p.all, ["#EAD8B6", "#E2C99E", "#D9BB8C"], [0, 0.6, 1])
        func shore(_ y: Double, _ k: Double) -> Double { 0.47 + 0.10 * sin(y * 4.2 + 0.6) + 0.035 * sin(y * 11 + k) + k * 0.018 }
        for (k, c, a) in [(3.2, "#BFA277", 0.55), (2.2, "#CFE6DC", 0.85), (1.3, "#8CD0CC", 1), (0, "#4FB3BE", 1), (-3, "#2C93AE", 1), (-7, "#1F759B", 1), (-12, "#185F89", 1)] as [(Double, String, Double)] {
            p.fill(p.path([(0, -0.02)] + (0...60).map { (shore(Double($0) / 60, k), Double($0) / 60) } + [(0, 1.02)]), c, a)
        }
        for k in [2.2, 1.2, -0.2, -2.6] { p.stroke((0...90).map { i in let y = Double(i) / 90; return (shore(y, k) + 0.006 * sin(y * 60 + k), y) }, "#FFFFFF", k > 1 ? 0.95 : 0.55, k > 1 ? 0.010 : 0.005) }
        for _ in 0..<130 {
            let y = Double.random(in: 0...1, using: &rng), x = Double.random(in: 0...max(0.02, shore(y, -4)), using: &rng)
            p.stroke([(x, y), (x + 0.02, y + 0.003)], "#FFFFFF", 0.20, 0.0025)
        }
        for _ in 0..<700 { p.disc(p.at(.random(in: 0.5...1, using: &rng), .random(in: 0...1, using: &rng)), p.s * 0.0016, "#A98B5C", 0.35) }
        let sets: [(Double, Double, Double, String, String)] = [
            (0.80, 0.16, 0.095, "#E4572E", "#FFF7EA"), (0.70, 0.40, 0.080, "#F2B134", "#FFF7EA"), (0.90, 0.53, 0.090, "#2E7DA6", "#FFF7EA"),
            (0.76, 0.74, 0.092, "#F4F0E6", "#E4572E"), (0.93, 0.87, 0.078, "#2F8F7B", "#FFF7EA"),
        ]
        for (x, y, r, a, b) in sets {
            let c = p.at(x, y), R = r * p.s
            p.soft(R * 0.12) { p in p.disc(CGPoint(x: c.x - R * 0.55, y: c.y + R * 0.5), R * 1.0, "#5C4526", 0.45) }
            for (i, dx) in [-1.35, 1.15].enumerated() {
                p.fill(CGPath(roundedRect: CGRect(x: c.x + R * dx, y: c.y + R * (i == 0 ? 0.3 : 0.7), width: R * 0.55, height: R * 1.35), cornerWidth: 3, cornerHeight: 3, transform: nil), i == 0 ? b : a, 0.95)
            }
            for i in 0..<10 {
                let seg = CGMutablePath(); seg.move(to: c)
                seg.addArc(center: c, radius: R, startAngle: Double(i) * .pi / 5, endAngle: Double(i + 1) * .pi / 5, clockwise: false); seg.closeSubpath()
                p.fill(seg, i.isMultiple(of: 2) ? a : b)
            }
            p.clip(CGPath(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2), transform: nil)) {
                p.linear(CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2), ["#FFFFFF", "#000000"], [0, 1], angle: 0.8, alpha: 0.20)
            }
            p.disc(c, R * 0.06, "#FFFFFF")
        }
    }

    private static func still(_ p: Pen) {
        p.linear(p.all, ["#C9B79F", "#BBA68D", "#A38C74"], [0, 0.6, 1], angle: 1.2)
        p.soft(p.s * 0.012) { p in
            for i in 0..<2 { for j in 0..<3 {
                let x = 0.10 + Double(i) * 0.23, y = 0.04 + Double(j) * 0.19
                p.fill(p.path([(x, y + 0.05), (x + 0.20, y), (x + 0.20, y + 0.165), (x, y + 0.215)]), "#FFE9C4", 0.55)
            } }
        }
        p.linear(CGRect(x: 0, y: p.h * 0.70, width: p.w, height: p.h * 0.30), ["#8A5B3C", "#6D432B", "#4A2B1D"], [0, 0.3, 1])
        p.linear(CGRect(x: 0, y: p.h * 0.70, width: p.w, height: p.h * 0.30), ["#FFD9A0", "#8A5B3C", "#4A2B1D"], [0, 0.6, 1], angle: 0.35, alpha: 0.38)
        let u = p.s, vase = p.at(0.70, 0.76)
        for (k, (dx, dy)) in [(-0.17, -0.46), (0.02, -0.55), (0.17, -0.42), (-0.05, -0.37)].enumerated() {
            let top = CGPoint(x: vase.x + dx * u, y: vase.y + dy * u), stem = CGMutablePath()
            stem.move(to: CGPoint(x: vase.x, y: vase.y - u * 0.2)); stem.addQuadCurve(to: top, control: CGPoint(x: vase.x + dx * u * 0.2, y: vase.y + dy * u * 0.7))
            p.ctx.setLineWidth(u * 0.006); p.ctx.setStrokeColor(RGB("#4F5B35").cg); p.ctx.addPath(stem); p.ctx.strokePath()
            for i in 0..<9 {
                let t = 0.42 + Double(i) * 0.07, side = i.isMultiple(of: 2) ? 1.0 : -1.0
                let at = CGPoint(x: vase.x + (top.x - vase.x) * t, y: vase.y - u * 0.2 + (top.y - vase.y + u * 0.2) * t)
                p.leaf(at, u * 0.075, angle: atan2(dy, dx) + side * 0.95, k.isMultiple(of: 2) ? "#6E7F4A" : "#55693D")
            }
        }
        p.soft(u * 0.02) { p in p.fill(CGPath(ellipseIn: CGRect(x: vase.x - u * 0.02, y: vase.y + u * 0.075, width: u * 0.30, height: u * 0.05), transform: nil), "#24120A", 0.55) }
        let body = CGMutablePath()
        body.move(to: CGPoint(x: vase.x - u * 0.035, y: vase.y - u * 0.22)); body.addLine(to: CGPoint(x: vase.x + u * 0.035, y: vase.y - u * 0.22))
        body.addCurve(to: CGPoint(x: vase.x + u * 0.06, y: vase.y + u * 0.11), control1: CGPoint(x: vase.x + u * 0.03, y: vase.y - u * 0.08), control2: CGPoint(x: vase.x + u * 0.16, y: vase.y - u * 0.02))
        body.addLine(to: CGPoint(x: vase.x - u * 0.06, y: vase.y + u * 0.11))
        body.addCurve(to: CGPoint(x: vase.x - u * 0.035, y: vase.y - u * 0.22), control1: CGPoint(x: vase.x - u * 0.16, y: vase.y - u * 0.02), control2: CGPoint(x: vase.x - u * 0.03, y: vase.y - u * 0.08))
        p.clip(body) { p.linear(CGRect(x: vase.x - u * 0.12, y: vase.y - u * 0.25, width: u * 0.24, height: u * 0.4), ["#FBF3E4", "#D9CDBA", "#7F7264"], [0, 0.45, 1], angle: 0) }
        for (x, y, r) in [(0.24, 0.80, 0.092), (0.41, 0.845, 0.088), (0.30, 0.90, 0.098)] {
            let c = p.at(x, y), R = r * u
            p.soft(u * 0.014) { p in p.fill(CGPath(ellipseIn: CGRect(x: c.x - R * 0.7, y: c.y + R * 0.55, width: R * 2.4, height: R * 0.65), transform: nil), "#200F08", 0.6) }
            p.ball(c, R, ["#FFC772", "#F08A1D", "#B4500C", "#5E2607"], light: CGPoint(x: -0.4, y: -0.45))
            p.disc(CGPoint(x: c.x + R * 0.18, y: c.y - R * 0.72), R * 0.07, "#4B4A22")
        }
    }

    private static func city(_ p: Pen) {
        var rng = Seeded(5)
        p.linear(p.all, ["#0A1130", "#25234F", "#6B3A5E", "#C9705A"], [0, 0.32, 0.52, 0.62])
        for layer in 0..<3 {
            var x = -0.03
            let tone = ["#3A2C52", "#1F1C3A", "#0E0F22"][layer]
            while x < 1.02 {
                let w = Double.random(in: 0.07...0.15, using: &rng), top = Double.random(in: 0.16...0.44, using: &rng) + Double(layer) * 0.055
                p.fill(p.path([(x, top), (x + w, top), (x + w, 0.70), (x, 0.70)]), tone)
                if layer > 0 {
                    for r in 0..<Int((0.66 - top) / 0.022) { for c in 0..<Int(w / 0.018) where Double.random(in: 0...1, using: &rng) < 0.38 {
                        let at = p.at(x + 0.008 + Double(c) * 0.018, top + 0.014 + Double(r) * 0.022)
                        p.ctx.setFillColor(RGB(["#FFD48A", "#FFB25E", "#CFE4FF"].randomElement(using: &rng)!).cg.copy(alpha: .random(in: 0.35...0.95, using: &rng))!)
                        p.ctx.fill(CGRect(x: at.x, y: at.y, width: p.w * 0.009, height: p.h * 0.010))
                    } }
                }
                x += w + 0.004
            }
        }
        p.linear(CGRect(x: 0, y: p.h * 0.70, width: p.w, height: p.h * 0.30), ["#2A2038", "#141226", "#0A0A16"], [0, 0.4, 1])
        let lights = ["#FF8A3C", "#FFCF6B", "#FF3E6C", "#4FD1E8", "#FFE3B0", "#A97BFF"]
        p.ctx.setBlendMode(.plusLighter)
        for i in 0..<16 {
            let x = Double.random(in: 0.02...0.98, using: &rng), c = lights[i % lights.count]
            p.soft(p.s * 0.02) { p in p.linear(CGRect(x: x * p.w - p.s * 0.014, y: p.h * 0.71, width: p.s * 0.028, height: p.h * .random(in: 0.12...0.27, using: &rng)), [c, "#000000"], [0, 1], alpha: 0.55) }
        }
        for i in 0..<34 {
            let c = p.at(.random(in: 0...1, using: &rng), .random(in: 0.50...0.72, using: &rng)), r = p.s * .random(in: 0.014...0.052, using: &rng), hex = lights[i % lights.count]
            p.disc(c, r, hex, 0.42); p.ctx.setStrokeColor(RGB(hex).cg.copy(alpha: 0.5)!); p.ctx.setLineWidth(p.s * 0.002); p.ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        p.ctx.setBlendMode(.normal)
    }

    private static func bloom(_ p: Pen) {
        var rng = Seeded(3)
        p.linear(p.all, ["#1F3A2E", "#12251F", "#0B1715"], [0, 0.6, 1], angle: 1.1)
        p.soft(p.s * 0.02) { p in for _ in 0..<34 { p.leaf(p.at(.random(in: -0.05...1.05, using: &rng), .random(in: -0.05...1.05, using: &rng)), p.s * .random(in: 0.14...0.30, using: &rng), angle: .random(in: 0...6.28, using: &rng), ["#2F5B43", "#3F7253", "#1E4635"].randomElement(using: &rng)!) } }
        let c = p.at(0.52, 0.48)
        for ring in stride(from: 9, through: 0, by: -1) {
            let r = p.s * (0.055 + 0.040 * Double(ring)), n = 7 + ring * 2
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi + Double(ring) * 0.37, t = Double(ring) / 9
                let from = RGB("#FFE1D2"), to = RGB("#D9466A"), k = 1 - t
                let mix = String(format: "#%02X%02X%02X", Int((to.r + (from.r - to.r) * t) * 255), Int((to.g + (from.g - to.g) * t) * 255), Int((to.b + (from.b - to.b) * t) * 255))
                p.petal(CGPoint(x: c.x + cos(a) * r * 0.62, y: c.y + sin(a) * r * 0.62), p.s * (0.085 + 0.016 * Double(ring)), angle: a, mix, shade: 0.25 + 0.3 * k)
            }
        }
        p.ball(c, p.s * 0.035, ["#FFD98A", "#E79A3C", "#8A3F1E"], light: CGPoint(x: -0.3, y: -0.3))
    }

    /// A painted face, so face tools can be shown and tested without anyone's picture.
    private static func portrait(_ p: Pen) {
        p.linear(p.all, ["#A9B7B4", "#8C9C9C", "#5D6B70"], [0, 0.55, 1], angle: 1.0)
        p.glow(p.at(0.22, 0.22), p.s * 0.7, "#F6EAD2", 0.55)
        let u = min(p.w, p.h * 0.8), c = CGPoint(x: p.w * 0.5, y: p.h * 0.44)
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: c.x + x * u, y: c.y + y * u) }
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: c.x + (x - rx) * u, y: c.y + (y - ry) * u, width: rx * 2 * u, height: ry * 2 * u), transform: nil) }
        func curve(_ pts: [(Double, Double)], closed: Bool = true) -> CGPath {
            let q = pts.map { at($0.0, $0.1) }, path = CGMutablePath(), n = q.count
            func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
            path.move(to: closed ? mid(q[n - 1], q[0]) : q[0])
            for i in 0..<(closed ? n : n - 1) { path.addQuadCurve(to: closed || i < n - 2 ? mid(q[i], q[(i + 1) % n]) : q[n - 1], control: q[i]) }
            return path
        }
        p.fill(curve([(-0.02, -0.40), (0.26, -0.34), (0.30, -0.05), (0.29, 0.25), (0.20, 0.40), (-0.20, 0.40), (-0.29, 0.25), (-0.30, -0.05), (-0.26, -0.34)]), "#2B1B16")
        p.clip(curve([(-0.09, 0.18), (0.09, 0.18), (0.10, 0.42), (0.62, 0.56), (0.66, 1.2), (-0.66, 1.2), (-0.62, 0.56), (-0.10, 0.42)])) {
            p.linear(CGRect(x: c.x - u * 0.6, y: c.y + u * 0.1, width: u * 1.2, height: u), ["#E2AE8C", "#C98F6E", "#A56A4E"], [0, 0.3, 0.6])
        }
        p.soft(u * 0.03) { p in p.fill(oval(0.01, 0.29, 0.13, 0.05), "#7A4430", 0.6) }
        p.fill(curve([(-0.66, 0.62), (-0.24, 0.47), (0, 0.60), (0.24, 0.47), (0.66, 0.62), (0.75, 1.3), (-0.75, 1.3)]), "#33504E")
        let face: [(Double, Double)] = [(0, -0.29), (0.15, -0.25), (0.205, -0.10), (0.20, 0.05), (0.165, 0.17), (0.085, 0.27), (0, 0.295), (-0.085, 0.27), (-0.165, 0.17), (-0.20, 0.05), (-0.205, -0.10), (-0.15, -0.25)]
        p.clip(curve(face)) {
            p.linear(CGRect(x: c.x - u * 0.22, y: c.y - u * 0.3, width: u * 0.44, height: u * 0.6), ["#F6CDAF", "#E9B392", "#C68A6A"], [0, 0.5, 1], angle: 0.35)
            p.soft(u * 0.035) { p in
                p.fill(oval(-0.105, 0.075, 0.055, 0.04), "#E98B7A", 0.40); p.fill(oval(0.105, 0.075, 0.055, 0.04), "#D97867", 0.40)
                p.fill(oval(0.19, 0.08, 0.05, 0.22), "#8F5238", 0.45); p.fill(oval(-0.06, -0.17, 0.08, 0.05), "#FFE9D4", 0.55)
            }
            p.soft(u * 0.012) { p in
                p.fill(oval(-0.083, -0.045, 0.062, 0.030), "#A9694E", 0.45); p.fill(oval(0.083, -0.045, 0.062, 0.030), "#A9694E", 0.45)
                p.fill(oval(0.022, 0.045, 0.013, 0.055), "#A9694E", 0.45); p.fill(oval(0, 0.105, 0.036, 0.012), "#99573E", 0.6); p.fill(oval(-0.008, 0.045, 0.010, 0.050), "#FFE6D0", 0.6)
                p.fill(oval(0, 0.222, 0.05, 0.010), "#A9694E", 0.45)
            }
        }
        for s in [-1.0, 1.0] {
            let eye = curve([(s * 0.036, -0.018), (s * 0.062, -0.040), (s * 0.095, -0.042), (s * 0.130, -0.020), (s * 0.100, -0.005), (s * 0.062, -0.004)])
            p.fill(eye, "#F7F1EA")
            p.clip(eye) {
                p.ball(at(s * 0.083, -0.022), u * 0.021, ["#8A5D3B", "#5E3B22", "#2A170D"], light: .zero); p.disc(at(s * 0.083, -0.022), u * 0.0095, "#0C0705")
                p.disc(at(s * 0.083 - 0.006, -0.030), u * 0.0042, "#FFFFFF"); p.soft(u * 0.006) { p in p.fill(oval(s * 0.083, -0.047, 0.06, 0.010), "#5A3425", 0.7) }
            }
            p.line(curve([(s * 0.034, -0.017), (s * 0.060, -0.041), (s * 0.097, -0.043), (s * 0.134, -0.022)], closed: false), "#2A1610", u * 0.0062)
            p.line(curve([(s * 0.036, -0.085), (s * 0.075, -0.102), (s * 0.115, -0.098), (s * 0.148, -0.076)], closed: false), "#3B251B", u * 0.014)
        }
        p.fill(oval(-0.016, 0.104, 0.007, 0.004), "#5E2C1E", 0.8); p.fill(oval(0.016, 0.104, 0.007, 0.004), "#5E2C1E", 0.8)
        p.fill(curve([(-0.070, 0.170), (-0.026, 0.152), (0, 0.158), (0.026, 0.152), (0.070, 0.170), (0.040, 0.198), (0, 0.207), (-0.040, 0.198)]), "#C06A62")
        p.line(curve([(-0.062, 0.171), (-0.02, 0.176), (0.02, 0.176), (0.062, 0.171)], closed: false), "#7B352F", u * 0.005)
        p.soft(u * 0.006) { p in p.fill(oval(-0.012, 0.188, 0.020, 0.005), "#F5B5A8", 0.7) }
        p.fill(curve([(-0.03, -0.31), (0.12, -0.30), (0.215, -0.20), (0.235, -0.02), (0.265, -0.05), (0.25, -0.27), (0.10, -0.40), (-0.12, -0.40), (-0.255, -0.27), (-0.265, -0.05), (-0.232, -0.02), (-0.20, -0.17), (-0.12, -0.25)]), "#36221B")
        for i in 0..<22 { let t = Double(i) / 21; p.line(curve([(-0.06 + t * 0.13, -0.385), (0.10 + t * 0.10, -0.34), (0.215 + t * 0.045, -0.20 + 0.05 * sin(t * 9)), (0.232 + t * 0.045, -0.04 + 0.09 * sin(t * 23))], closed: false), "#8A5E42", u * 0.0014, 0.30) }
    }
}

/// A few drawing shortcuts in unit coordinates, top-left origin.
private nonisolated struct Pen {
    let ctx: CGContext
    let w: CGFloat, h: CGFloat
    var s: CGFloat { min(w, h) }
    var all: CGRect { CGRect(x: 0, y: 0, width: w, height: h) }

    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }

    func path(_ pts: [(Double, Double)]) -> CGPath {
        let p = CGMutablePath(); p.addLines(between: pts.map { at($0.0, $0.1) }); p.closeSubpath(); return p
    }

    func fill(_ path: CGPath, _ hex: String, _ alpha: CGFloat = 1) { ctx.setFillColor(RGB(hex).cg.copy(alpha: alpha)!); ctx.addPath(path); ctx.fillPath() }
    func disc(_ c: CGPoint, _ r: CGFloat, _ hex: String, _ alpha: CGFloat = 1) { fill(CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil), hex, alpha) }

    func line(_ path: CGPath, _ hex: String, _ width: CGFloat, _ alpha: CGFloat = 1) {
        ctx.setStrokeColor(RGB(hex).cg.copy(alpha: alpha)!); ctx.setLineWidth(width); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.addPath(path); ctx.strokePath()
    }

    func stroke(_ pts: [(Double, Double)], _ hex: String, _ alpha: CGFloat, _ width: Double) {
        let p = CGMutablePath(); p.addLines(between: pts.map { at($0.0, $0.1) }); line(p, hex, width * s, alpha)
    }

    func clip(_ path: CGPath, _ body: () -> Void) { ctx.saveGState(); ctx.addPath(path); ctx.clip(); body(); ctx.restoreGState() }

    /// Draws shapes with a blurred edge: they are painted off the page and only their shadow lands on it.
    func soft(_ blur: CGFloat, _ body: (Pen) -> Void) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.5; format.opaque = false; format.preferredRange = .standard
        let layer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { body(Pen(ctx: $0.cgContext, w: w, h: h)) }
        let image = CIImage(cgImage: layer.cgImage!)
        guard let out = Renderer.cgImage(image.clampedToExtent().applyingGaussianBlur(sigma: blur * 0.5).cropped(to: image.extent), colorSpace: Renderer.srgb) else { return }
        ctx.saveGState(); ctx.translateBy(x: 0, y: h); ctx.scaleBy(x: 1, y: -1); ctx.draw(out, in: all); ctx.restoreGState()
    }

    func linear(_ r: CGRect, _ hex: [String], _ stops: [CGFloat], angle: Double = .pi / 2, alpha: CGFloat = 1) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: hex.map { RGB($0).cg } as CFArray, locations: stops)!
        ctx.saveGState(); ctx.clip(to: r); ctx.setAlpha(alpha)
        let d = CGVector(dx: cos(angle), dy: sin(angle)), reach = (abs(d.dx) * r.width + abs(d.dy) * r.height) / 2
        ctx.drawLinearGradient(g, start: CGPoint(x: r.midX - d.dx * reach, y: r.midY - d.dy * reach), end: CGPoint(x: r.midX + d.dx * reach, y: r.midY + d.dy * reach), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    func glow(_ c: CGPoint, _ r: CGFloat, _ hex: String, _ alpha: CGFloat) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [RGB(hex).cg.copy(alpha: alpha)!, RGB(hex).cg.copy(alpha: alpha * 0.3)!, RGB(hex).cg.copy(alpha: 0)!] as CFArray, locations: [0, 0.35, 1])!
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
    }

    func ball(_ c: CGPoint, _ r: CGFloat, _ hex: [String], light: CGPoint) {
        clip(CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)) {
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: hex.map { RGB($0).cg } as CFArray, locations: nil)!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: c.x + light.x * r, y: c.y + light.y * r), startRadius: 0, endCenter: c, endRadius: r * 1.25, options: .drawsAfterEndLocation)
        }
    }

    func leaf(_ at: CGPoint, _ length: CGFloat, angle: Double, _ hex: String) {
        ctx.saveGState(); ctx.translateBy(x: at.x, y: at.y); ctx.rotate(by: angle)
        let p = CGMutablePath(); p.move(to: .zero)
        p.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: length * 0.45, y: -length * 0.30)); p.addQuadCurve(to: .zero, control: CGPoint(x: length * 0.45, y: length * 0.30))
        fill(p, hex); ctx.restoreGState()
    }

    func petal(_ at: CGPoint, _ length: CGFloat, angle: Double, _ hex: String, shade: Double) {
        ctx.saveGState(); ctx.translateBy(x: at.x, y: at.y); ctx.rotate(by: angle)
        let p = CGMutablePath(); p.move(to: CGPoint(x: -length * 0.3, y: 0))
        p.addCurve(to: CGPoint(x: length, y: 0), control1: CGPoint(x: length * 0.1, y: -length * 0.62), control2: CGPoint(x: length * 0.85, y: -length * 0.45))
        p.addCurve(to: CGPoint(x: -length * 0.3, y: 0), control1: CGPoint(x: length * 0.85, y: length * 0.45), control2: CGPoint(x: length * 0.1, y: length * 0.62))
        ctx.saveGState(); ctx.setShadow(offset: .zero, blur: length * 0.22, color: CGColor(gray: 0, alpha: 0.45)); fill(p, hex); ctx.restoreGState()
        clip(p) { linear(CGRect(x: -length * 0.3, y: -length * 0.6, width: length * 1.3, height: length * 1.2), ["#5A0F2A", hex], [0, 0.75], angle: 0, alpha: shade) }
        ctx.restoreGState()
    }
}
