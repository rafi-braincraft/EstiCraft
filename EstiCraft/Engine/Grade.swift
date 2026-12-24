import CoreImage
import Foundation

/// A colour grade written as a handful of numbers. It is baked into a lookup table once, then
/// applied on the GPU, so any grade costs the same as any other.
nonisolated struct Grade: Codable, Hashable, Sendable {
    /// Output at inputs 0, ¼, ½, ¾ and 1, for all channels and for each one.
    var curve: [Double]?
    var r: [Double]?
    var g: [Double]?
    var b: [Double]?
    var sat: Double?
    var vib: Double?
    var warm: Double?
    var tint: Double?
    var shadow: String?
    var shadowAmt: Double?
    var light: String?
    var lightAmt: Double?
    /// Channel weights for black and white.
    var mono: [Double]?
    /// Hue name → degrees of shift, saturation multiplier, brightness offset.
    var hues: [String: [Double]]?
    var fade: Double?

    static let hueCenters: [String: Double] = ["red": 0, "orange": 30, "yellow": 58, "green": 120, "aqua": 180, "blue": 222, "purple": 272, "magenta": 322]
}

nonisolated enum LUT {
    static let size = 33
    private static let cache = Locked<[Grade: Data]>([:])

    static func filter(_ grade: Grade, _ image: CIImage) -> CIImage {
        let data = cache.withLock { $0[grade] } ?? {
            let made = build(grade)
            cache.withLock { $0[grade] = made }
            return made
        }()
        let f = CIFilter(name: "CIColorCubeWithColorSpace")!
        f.setValue(size, forKey: "inputCubeDimension")
        f.setValue(data, forKey: "inputCubeData")
        f.setValue(CGColorSpace(name: CGColorSpace.displayP3)!, forKey: "inputColorSpace")
        f.setValue(image, forKey: kCIInputImageKey)
        return f.outputImage!.cropped(to: image.extent)
    }

    static func build(_ grade: Grade) -> Data {
        let n = size
        let mixer = Mixer(grade)
        var out = [Float](repeating: 1, count: n * n * n * 4)
        out.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let base = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { bi in
                var o = bi * n * n * 4
                for gi in 0..<n {
                    for ri in 0..<n {
                        let c = mixer.apply(Double(ri) / Double(n - 1), Double(gi) / Double(n - 1), Double(bi) / Double(n - 1))
                        base[o] = Float(c.0); base[o + 1] = Float(c.1); base[o + 2] = Float(c.2)
                        o += 4
                    }
                }
            }
        }
        return out.withUnsafeBytes { Data($0) }
    }

    /// Grade parameters unpacked into plain arrays for speed.
    struct Mixer: Sendable {
        let master: [Double], red: [Double], green: [Double], blue: [Double]
        let sat: Double, vib: Double, fade: Double
        let gain: (Double, Double, Double)
        let shadow: (Double, Double, Double), shadowAmt: Double
        let light: (Double, Double, Double), lightAmt: Double
        let mono: [Double]?
        let hues: [(center: Double, shift: Double, sat: Double, lum: Double)]

        init(_ g: Grade) {
            master = Self.table(g.curve); red = Self.table(g.r); green = Self.table(g.g); blue = Self.table(g.b)
            sat = g.sat ?? 1; vib = g.vib ?? 0; fade = g.fade ?? 0
            let w = g.warm ?? 0, t = g.tint ?? 0
            gain = (1 + 0.14 * w + 0.05 * t, 1 + 0.01 * w - 0.07 * t, 1 - 0.16 * w + 0.05 * t)
            shadow = Self.direction(g.shadow); shadowAmt = g.shadowAmt ?? 0
            light = Self.direction(g.light); lightAmt = g.lightAmt ?? 0
            mono = g.mono
            hues = (g.hues ?? [:]).compactMap { name, v in
                Grade.hueCenters[name].map { ($0, v[0], v.count > 1 ? v[1] : 1, v.count > 2 ? v[2] : 0) }
            }
        }

        /// The hue of a tint without its brightness, so split toning never darkens or lightens.
        static func direction(_ hex: String?) -> (Double, Double, Double) {
            guard let hex else { return (0, 0, 0) }
            let c = RGB(hex), l = c.luma
            let m = max(abs(c.r - l), abs(c.g - l), abs(c.b - l), 0.001) * 2
            return ((c.r - l) / m, (c.g - l) / m, (c.b - l) / m)
        }

        /// 256-step table through five points, with slopes limited so the curve never overshoots.
        static func table(_ points: [Double]?) -> [Double] {
            let y = points ?? [0, 0.25, 0.5, 0.75, 1], h = 0.25
            let d = (0..<4).map { (y[$0 + 1] - y[$0]) / h }
            var m = [d[0]] + (1..<4).map { d[$0 - 1] * d[$0] <= 0 ? 0 : 2 * d[$0 - 1] * d[$0] / (d[$0 - 1] + d[$0]) } + [d[3]]
            for i in 0..<4 where d[i] == 0 { m[i] = 0; m[i + 1] = 0 }
            return (0...255).map { k in
                let x = Double(k) / 255, i = min(Int(x / h), 3), t = (x - Double(i) * h) / h
                let a = (1 + 2 * t) * (1 - t) * (1 - t), b = t * (1 - t) * (1 - t), c = t * t * (3 - 2 * t), e = t * t * (t - 1)
                return a * y[i] + b * h * m[i] + c * y[i + 1] + e * h * m[i + 1]
            }
        }

        private func look(_ t: [Double], _ x: Double) -> Double {
            let p = min(max(x, 0), 1) * 255, i = min(Int(p), 254)
            return t[i] + (t[i + 1] - t[i]) * (p - Double(i))
        }

        func apply(_ r0: Double, _ g0: Double, _ b0: Double) -> (Double, Double, Double) {
            var r = r0 * gain.0, g = g0 * gain.1, b = b0 * gain.2
            if let mono { let v = r * mono[0] + g * mono[1] + b * mono[2]; r = v; g = v; b = v }
            let hi = max(r, g, b), lo = min(r, g, b), chroma = hi - lo
            if !hues.isEmpty, chroma > 0.0001 {
                var hue = hi == r ? (g - b) / chroma : hi == g ? 2 + (b - r) / chroma : 4 + (r - g) / chroma
                hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
                var shift = 0.0, sm = 1.0, lum = 0.0
                for e in hues {
                    var d = abs(hue - e.center); if d > 180 { d = 360 - d }
                    guard d < 48 else { continue }
                    let w = 0.5 + 0.5 * cos(d / 48 * .pi)
                    shift += e.shift * w; sm *= 1 + (e.sat - 1) * w; lum += e.lum * w
                }
                let c = min(chroma * sm, 1), strength = min(chroma * 2.5, 1)
                let mid = (hi + lo) / 2 + lum * strength
                (r, g, b) = Self.rgb(hue: hue + shift, chroma: c, mid: mid)
            }
            var l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let s = sat + vib * (1 - min(chroma * 1.6, 1))
            r = l + (r - l) * s; g = l + (g - l) * s; b = l + (b - l) * s
            r = look(red, look(master, r)); g = look(green, look(master, g)); b = look(blue, look(master, b))
            l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let sw = shadowAmt * (1 - l) * (1 - l), hw = lightAmt * l * l
            r += shadow.0 * sw + light.0 * hw
            g += shadow.1 * sw + light.1 * hw
            b += shadow.2 * sw + light.2 * hw
            let f = { (v: Double) in min(max(v * (1 - 0.22 * fade) + 0.13 * fade, 0), 1) }
            return (f(r), f(g), f(b))
        }

        private static func rgb(hue: Double, chroma c: Double, mid: Double) -> (Double, Double, Double) {
            let h = (hue + 720).truncatingRemainder(dividingBy: 360) / 60, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = mid - c / 2
            switch Int(h) {
            case 0: return (c + m, x + m, m)
            case 1: return (x + m, c + m, m)
            case 2: return (m, c + m, x + m)
            case 3: return (m, x + m, c + m)
            case 4: return (x + m, m, c + m)
            default: return (c + m, m, x + m)
            }
        }
    }
}

/// `#RRGGBB` as three components.
nonisolated struct RGB: Hashable, Sendable {
    var r: Double, g: Double, b: Double

    init(_ hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        r = Double(v >> 16 & 255) / 255; g = Double(v >> 8 & 255) / 255; b = Double(v & 255) / 255
    }

    var tuple: (Double, Double, Double) { (r, g, b) }
    var vector: CIVector { CIVector(x: r, y: g, z: b) }
    var ci: CIColor { CIColor(red: r, green: g, blue: b, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? .gray }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var luma: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
}

/// Small lock around shared state that several render threads touch.
nonisolated final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body(&value)
    }
}
