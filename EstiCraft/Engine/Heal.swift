import CoreGraphics
import CoreImage
import Foundation

/// Removes a brushed area by rebuilding it from the rest of the photo (PatchMatch).
///
/// Matching runs on a small copy, which is fast and sees large structures. The fill is then copied
/// from the full-size photo using those matches, so skin, grass and brick keep their real texture.
nonisolated enum Heal {
    struct Result { var image: CGImage; var rect: CGRect }

    /// `mask` is white where the photo should be replaced. Both images cover the whole photo.
    static func run(photo: CIImage, mask: CIImage, context: CIContext = Renderer.context) -> Result? {
        let e = photo.extent
        guard let hole = bounds(of: mask.placed(in: e), in: e, context), hole.width > 1, hole.height > 1 else { return nil }
        let margin = max(hole.width, hole.height) * 1.4 + 24
        let region = hole.insetBy(dx: -margin, dy: -margin).intersection(e).integral
        let fullScale = min(1, 1400 / max(region.width, region.height)), smallScale = min(fullScale, 150 / max(region.width, region.height))
        guard let full = Bitmap(photo, region, fullScale, context), let small = Bitmap(photo, region, smallScale, context),
              let fullMask = Bitmap(mask.placed(in: e), region, fullScale, context), let smallMask = Bitmap(mask.placed(in: e), region, smallScale, context) else { return nil }
        guard let match = Solver(small, smallMask).solve() else { return nil }
        guard let image = paste(match, small: small, full: full, mask: fullMask) else { return nil }
        return Result(image: image, rect: CGRect(x: region.minX / e.width, y: 1 - region.maxY / e.height, width: region.width / e.width, height: region.height / e.height))
    }

    private static func bounds(of mask: CIImage, in e: CGRect, _ context: CIContext) -> CGRect? {
        let s = min(1, 400 / max(e.width, e.height))
        guard let m = Bitmap(mask, e, s, context) else { return nil }
        var box: (Int, Int, Int, Int)?
        for y in 0..<m.h { for x in 0..<m.w where m.px[(y * m.w + x) * 4] > 60 {
            box = box.map { (min($0.0, x), min($0.1, y), max($0.2, x), max($0.3, y)) } ?? (x, y, x, y)
        } }
        return box.map { b in CGRect(x: e.minX + CGFloat(b.0) / s, y: e.minY + (CGFloat(m.h - 1 - b.3)) / s, width: CGFloat(b.2 - b.0 + 1) / s, height: CGFloat(b.3 - b.1 + 1) / s) }
    }

    /// Eight-bit pixels of part of an image, top row first.
    struct Bitmap {
        let w: Int, h: Int
        var px: [UInt8]

        init(w: Int, h: Int, px: [UInt8]) { self.w = w; self.h = h; self.px = px }

        init?(_ image: CIImage, _ rect: CGRect, _ scale: CGFloat, _ context: CIContext) {
            w = max(1, Int((rect.width * scale).rounded())); h = max(1, Int((rect.height * scale).rounded()))
            px = [UInt8](repeating: 0, count: w * h * 4)
            let fitted = image.cropped(to: rect).transformed(by: .init(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: .init(scaleX: CGFloat(w) / rect.width, y: CGFloat(h) / rect.height), highQualityDownsample: true)
            context.render(fitted, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: Renderer.p3)
        }
    }

    /// For every pixel of the small hole, the offset to the place it should be copied from.
    /// `shift` is the colour to add so that the copy meets its surroundings without a seam.
    struct Match { var w: Int; var h: Int; var dx: [Int32]; var dy: [Int32]; var hole: [Bool]; var shift: [Float]; var color: [Float] }

    /// Spreads the colours around the hole smoothly across it (Laplace's equation, solved with over-relaxation).
    private static func diffuse(_ c: inout [Float], w: Int, h: Int, hole: [Bool]) {
        let inside = (0..<w * h).filter { hole[$0] }
        guard !inside.isEmpty else { return }
        // Start from the average of the rim. What the hole held before must not leak into the result.
        var rim: (Float, Float, Float) = (0, 0, 0), count: Float = 0, box = (w, h, -1, -1)
        for i in inside {
            let x = i % w, y = i / w
            box = (min(box.0, x), min(box.1, y), max(box.2, x), max(box.3, y))
            for (n, ok) in [(i - 1, x > 0), (i + 1, x < w - 1), (i - w, y > 0), (i + w, y < h - 1)] where ok && !hole[n] {
                rim.0 += c[n * 4]; rim.1 += c[n * 4 + 1]; rim.2 += c[n * 4 + 2]; count += 1
            }
        }
        guard count > 0 else { return }
        let span = max(box.2 - box.0, box.3 - box.1) + 2, omega = 2 / (1 + sin(Float.pi / Float(span)))
        c.withUnsafeMutableBufferPointer { c in
            for i in inside { c[i * 4] = rim.0 / count; c[i * 4 + 1] = rim.1 / count; c[i * 4 + 2] = rim.2 / count }
            for _ in 0..<span * 2 + 16 {
                for i in inside {
                    let x = i % w, y = i / w
                    for k in 0..<3 {
                        var sum: Float = 0, n: Float = 0
                        if x > 0 { sum += c[(i - 1) * 4 + k]; n += 1 }; if x < w - 1 { sum += c[(i + 1) * 4 + k]; n += 1 }
                        if y > 0 { sum += c[(i - w) * 4 + k]; n += 1 }; if y < h - 1 { sum += c[(i + w) * 4 + k]; n += 1 }
                        c[i * 4 + k] += omega * (sum / n - c[i * 4 + k])
                    }
                }
            }
        }
    }

    struct Solver {
        private let w: Int, h: Int, r = 3
        private var color: [Float]
        private var hole: [Bool]

        init(_ image: Bitmap, _ mask: Bitmap) {
            w = image.w; h = image.h
            color = image.px.map(Float.init)
            hole = (0..<w * h).map { mask.px[$0 * 4] > 40 }
        }

        func solve() -> Match? {
            var levels: [(w: Int, h: Int, color: [Float], hole: [Bool])] = [(w, h, color, hole)]
            while let last = levels.last, min(last.w, last.h) > 56, levels.count < 5 { levels.append(Self.half(last)) }
            var match: Match?
            for (i, level) in levels.enumerated().reversed() {
                // The smallest copies can be too small to hold a clean patch. The next size up starts afresh.
                if let m = Self.refine(level, from: match, passes: i == 0 ? 4 : 8, r: r) { match = m } else if i == 0 { return nil }
            }
            return match
        }

        private static func half(_ a: (w: Int, h: Int, color: [Float], hole: [Bool])) -> (w: Int, h: Int, color: [Float], hole: [Bool]) {
            let w = a.w / 2, h = a.h / 2
            var c = [Float](repeating: 0, count: w * h * 4), m = [Bool](repeating: false, count: w * h)
            for y in 0..<h { for x in 0..<w {
                var n: Float = 0, o = (y * w + x) * 4
                for j in 0..<2 { for i in 0..<2 {
                    let s = (y * 2 + j) * a.w + x * 2 + i
                    if a.hole[s] { m[y * w + x] = true } else { for k in 0..<3 { c[o + k] += a.color[s * 4 + k] }; n += 1 }
                } }
                if n > 0 { for k in 0..<3 { c[o + k] /= n } }
                o = 0
            } }
            return (w, h, c, m)
        }

        private static func refine(_ level: (w: Int, h: Int, color: [Float], hole: [Bool]), from coarse: Match?, passes: Int, r: Int) -> Match? {
            let w = level.w, h = level.h, count = w * h
            var color = level.color
            let hole = level.hole
            guard w > r * 2 + 2, h > r * 2 + 2 else { return nil }
            // A patch may be copied from only if it stays inside the frame and clear of the hole.
            var blocked = [Int32](repeating: 0, count: (w + 1) * (h + 1))
            for y in 0..<h { for x in 0..<w {
                blocked[(y + 1) * (w + 1) + x + 1] = (hole[y * w + x] ? 1 : 0) + blocked[y * (w + 1) + x + 1] + blocked[(y + 1) * (w + 1) + x] - blocked[y * (w + 1) + x]
            } }
            var sources: [Int32] = [], valid = [Bool](repeating: false, count: count)
            for y in r..<(h - r) { for x in r..<(w - r) {
                let a = (y - r) * (w + 1), b = (y + r + 1) * (w + 1)
                if blocked[b + x + r + 1] - blocked[a + x + r + 1] - blocked[b + x - r] + blocked[a + x - r] == 0 { valid[y * w + x] = true; sources.append(Int32(y * w + x)) }
            } }
            guard sources.count > 20 else { return nil }
            let targets = (0..<count).filter { i in
                let x = i % w, y = i / w
                for j in max(0, y - r)...min(h - 1, y + r) { for k in max(0, x - r)...min(w - 1, x + r) where hole[j * w + k] { return true } }
                return false
            }
            var rng = Seeded(UInt64(w * 31 + h))
            var from = [Int32](repeating: -1, count: count), cost = [Float](repeating: .greatestFiniteMagnitude, count: count)
            // The tint each copied patch needs to fit its new place.
            var tint = [Float](repeating: 0, count: count * 3)

            /// How badly the patch at `s` fits the one at `t`. A difference in tint counts little, because it can be corrected.
            func distance(_ c: UnsafeBufferPointer<Float>, _ t: Int, _ s: Int, _ limit: Float, known: UnsafeBufferPointer<Bool>? = nil) -> (Float, (Float, Float, Float)) {
                let tx = t % w, ty = t / w
                var square: Float = 0, n: Float = 0, x: Float = 0, y: Float = 0, z: Float = 0
                for j in -r...r where ty + j >= 0 && ty + j < h {
                    for k in -r...r where tx + k >= 0 && tx + k < w {
                        let i = t + j * w + k, a = i * 4, b = (s + j * w + k) * 4
                        if let known, !known[i] { continue }
                        let dx = c[a] - c[b], dy = c[a + 1] - c[b + 1], dz = c[a + 2] - c[b + 2]
                        square += dx * dx + dy * dy + dz * dz; x += dx; y += dy; z += dz; n += 1
                    }
                    if n > 0, square - (x * x + y * y + z * z) / n > limit * n { return (.greatestFiniteMagnitude, (0, 0, 0)) }
                }
                guard n > 0 else { return (.greatestFiniteMagnitude, (0, 0, 0)) }
                let shift = (min(max(x / n, -28), 28), min(max(y / n, -28), 28), min(max(z / n, -28), 28))
                // Σ(d - shift)² plus a price for the shift itself.
                let own = shift.0 * shift.0 + shift.1 * shift.1 + shift.2 * shift.2
                let left = square - 2 * (shift.0 * x + shift.1 * y + shift.2 * z) + n * own
                return (left / n + own * 0.25, shift)
            }

            if let coarse {
                for t in targets {
                    let cx = min(t % w / 2, coarse.w - 1), cy = min(t / w / 2, coarse.h - 1), i = cy * coarse.w + cx
                    let sx = t % w + Int(coarse.dx[i]) * 2, sy = t / w + Int(coarse.dy[i]) * 2
                    let fits = (0..<w).contains(sx) && (0..<h).contains(sy) && valid[sy * w + sx] && (coarse.dx[i] != 0 || coarse.dy[i] != 0)
                    from[t] = fits ? Int32(sy * w + sx) : sources[Int.random(in: 0..<sources.count, using: &rng)]
                    if hole[t] { for k in 0..<3 { color[t * 4 + k] = coarse.color[i * 4 + k] } }
                }
            } else {
                // The smallest copy is filled ring by ring from the rim inwards, so edges carry on across the hole.
                var known = hole.map { !$0 }, layer: [Int] = targets.filter { !hole[$0] }
                while !layer.isEmpty {
                    for t in layer {
                        var best = Float.greatestFiniteMagnitude, shift: (Float, Float, Float) = (0, 0, 0)
                        color.withUnsafeBufferPointer { c in known.withUnsafeBufferPointer { known in
                            for s in sources {
                                let d = distance(c, t, Int(s), best, known: known)
                                if d.0 < best { best = d.0; shift = d.1; from[t] = s }
                            }
                        } }
                        if hole[t], from[t] >= 0 {
                            let s = Int(from[t]) * 4
                            color[t * 4] = color[s] + shift.0; color[t * 4 + 1] = color[s + 1] + shift.1; color[t * 4 + 2] = color[s + 2] + shift.2
                        }
                    }
                    for t in layer { known[t] = true }
                    layer = targets.filter { t in !known[t] && [(t % w > 0, t - 1), (t % w < w - 1, t + 1), (t >= w, t - w), (t < count - w, t + w)].contains { $0.0 && known[$0.1] } }
                }
            }
            // How far each pixel lies inside the hole. Patches near the rim know more, so they count more.
            var depth = [Float](repeating: 0, count: count), edge = targets.filter { hole[$0] }, step: Float = 0
            var open = hole
            while !edge.isEmpty {
                step += 1
                let peel = edge.filter { t in t % w == 0 || t % w == w - 1 || t < w || t >= count - w || !open[t - 1] || !open[t + 1] || !open[t - w] || !open[t + w] }
                guard !peel.isEmpty else { break }
                for t in peel { depth[t] = step }
                for t in peel { open[t] = false }
                edge = edge.filter { open[$0] }
            }
            let trust = depth.map { pow(1.25, -$0) }

            func vote() {
                var next = color
                // Good matches decide. The spread of the costs sets how strict that is.
                let sorted = targets.map { cost[$0] }.sorted(), sigma = max(sorted[sorted.count * 3 / 4], 4)
                color.withUnsafeBufferPointer { c in
                    for i in targets where hole[i] {
                        let x = i % w, y = i / w
                        var sum: (Float, Float, Float) = (0, 0, 0), total: Float = 0
                        for j in max(0, y - r)...min(h - 1, y + r) { for k in max(0, x - r)...min(w - 1, x + r) {
                            let t = j * w + k
                            guard from[t] >= 0 else { continue }
                            let s = Int(from[t]) + (i - t)
                            guard s >= 0, s < count, !hole[s] else { continue }
                            let weight = trust[t] * exp(-cost[t] / (2 * sigma)) + 1e-6
                            sum.0 += (c[s * 4] + tint[t * 3]) * weight; sum.1 += (c[s * 4 + 1] + tint[t * 3 + 1]) * weight; sum.2 += (c[s * 4 + 2] + tint[t * 3 + 2]) * weight; total += weight
                        } }
                        if total > 0 { next[i * 4] = sum.0 / total; next[i * 4 + 1] = sum.1 / total; next[i * 4 + 2] = sum.2 / total }
                    }
                }
                color = next
            }
            for pass in 0..<passes {
                color.withUnsafeBufferPointer { c in
                    for t in targets { cost[t] = distance(c, t, Int(from[t]), .greatestFiniteMagnitude).0 }
                    for sweep in 0..<2 {
                        let forward = (sweep + pass).isMultiple(of: 2), step = forward ? 1 : -1
                        for t in forward ? targets : targets.reversed() {
                            func attempt(_ s: Int) {
                                guard s >= 0, s < count, valid[s], s != Int(from[t]) else { return }
                                let d = distance(c, t, s, cost[t]).0
                                if d < cost[t] { cost[t] = d; from[t] = Int32(s) }
                            }
                            for n in [t - step, t - step * w] where n >= 0 && n < count && from[n] >= 0 { attempt(Int(from[n]) + t - n) }
                            var reach = max(w, h)
                            while reach > 1 {
                                let sx = Int(from[t]) % w + Int.random(in: -reach...reach, using: &rng), sy = Int(from[t]) / w + Int.random(in: -reach...reach, using: &rng)
                                if (0..<w).contains(sx), (0..<h).contains(sy) { attempt(sy * w + sx) }
                                reach /= 2
                            }
                        }
                    }
                    for t in targets { let d = distance(c, t, Int(from[t]), .greatestFiniteMagnitude); cost[t] = d.0; tint[t * 3] = d.1.0; tint[t * 3 + 1] = d.1.1; tint[t * 3 + 2] = d.1.2 }
                }
                vote()
            }
            var match = Match(w: w, h: h, dx: [Int32](repeating: 0, count: count), dy: [Int32](repeating: 0, count: count), hole: hole, shift: [Float](repeating: 0, count: count * 4), color: color)
            // Each pixel is copied with the tint its patch needs. What is still missing along the rim
            // is spread across the hole, so no seam remains.
            var gap = [Float](repeating: 0, count: count * 4)
            for t in targets where !hole[t] { for k in 0..<3 {
                // A large gap is an object that ends at the rim, not a seam, and must not bleed inwards.
                let d = level.color[t * 4 + k] - level.color[Int(from[t]) * 4 + k] - tint[t * 3 + k]
                gap[t * 4 + k] = abs(d) < 18 ? d : 0
            } }
            Heal.diffuse(&gap, w: w, h: h, hole: hole)
            for t in targets where from[t] >= 0 { for k in 0..<3 { match.shift[t * 4 + k] = tint[t * 3 + k] + gap[t * 4 + k] } }
            for t in targets where from[t] >= 0 { match.dx[t] = from[t] % Int32(w) - Int32(t % w); match.dy[t] = from[t] / Int32(w) - Int32(t / w) }
            match.color = color
            return match
        }
    }

    private static func paste(_ m: Match, small: Bitmap, full: Bitmap, mask: Bitmap) -> CGImage? {
        let sx = Float(m.w) / Float(full.w), sy = Float(m.h) / Float(full.h)
        var out = [UInt8](repeating: 0, count: full.w * full.h * 4)
        for y in 0..<full.h { for x in 0..<full.w {
            let o = (y * full.w + x) * 4, a = Float(mask.px[o]) / 255
            guard a > 0.004 else { continue }
            // Average the four nearest matches so their borders do not show.
            let fx = (Float(x) + 0.5) * sx - 0.5, fy = (Float(y) + 0.5) * sy - 0.5, ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
            var sum: (Float, Float, Float) = (0, 0, 0), total: Float = 0
            for j in 0...1 { for i in 0...1 {
                let cx = min(max(ix + i, 0), m.w - 1), cy = min(max(iy + j, 0), m.h - 1), c = cy * m.w + cx
                let qx = x + Int((Float(m.dx[c]) / sx).rounded()), qy = y + Int((Float(m.dy[c]) / sy).rounded())
                guard (0..<full.w).contains(qx), (0..<full.h).contains(qy) else { continue }
                let weight = max(0.001, (1 - abs(fx - Float(cx))) * (1 - abs(fy - Float(cy)))), q = (qy * full.w + qx) * 4
                let s = c * 4
                sum.0 += (Float(full.px[q]) + m.shift[s]) * weight; sum.1 += (Float(full.px[q + 1]) + m.shift[s + 1]) * weight; sum.2 += (Float(full.px[q + 2]) + m.shift[s + 2]) * weight; total += weight
            } }
            guard total > 0 else { continue }
            out[o] = UInt8(min(max(sum.0 / total * a, 0), 255)); out[o + 1] = UInt8(min(max(sum.1 / total * a, 0), 255)); out[o + 2] = UInt8(min(max(sum.2 / total * a, 0), 255))
            out[o + 3] = UInt8(a * 255)
        } }
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: full.w, height: full.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: full.w * 4, space: Renderer.p3,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
