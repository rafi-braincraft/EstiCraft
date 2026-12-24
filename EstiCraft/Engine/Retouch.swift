import CoreImage
import CoreGraphics

/// Landmarks of one face as unit points, bottom-left origin.
nonisolated struct FaceMap: Codable, Hashable, Sendable {
    var contour: [CGPoint]
    var leftEye: [CGPoint], rightEye: [CGPoint]
    var leftBrow: [CGPoint], rightBrow: [CGPoint]
    var nose: [CGPoint]
    var outerLips: [CGPoint], innerLips: [CGPoint]
    var leftPupil: CGPoint, rightPupil: CGPoint
}

/// A face measured in the pixels of one image, with its masks drawn on first use.
nonisolated final class FaceRegion: @unchecked Sendable {
    let roi: CGRect
    let width: CGFloat
    let right: CGVector, up: CGVector
    private let map: FaceMap
    private let size: CGSize
    private let masks = Locked<[String: CIImage]>([:])

    init(_ map: FaceMap, size: CGSize) {
        self.map = map; self.size = size
        let pts = map.contour.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let box = pts.dropFirst().reduce(CGRect(origin: pts[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        width = max(box.width, 8)
        roi = box.insetBy(dx: -width * 0.55, dy: -width * 0.75).integral
        let l = map.leftEye.center, r = map.rightEye.center
        let dx = (r.x - l.x) * size.width, dy = (r.y - l.y) * size.height, d = max(hypot(dx, dy), 0.001)
        right = CGVector(dx: dx / d, dy: dy / d); up = CGVector(dx: -dy / d, dy: dx / d)
    }

    func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
    func px(_ ps: [CGPoint]) -> [CGPoint] { ps.map(px) }

    /// Soft greyscale mask covering the region. Names: skin, lips, teeth, eyes, iris, lids, cheeks.
    func mask(_ name: String) -> CIImage {
        if let hit = masks.withLock({ $0[name] }) { return hit }
        let made = draw(name)
        masks.withLock { $0[name] = made }
        return made
    }

    private func draw(_ name: String) -> CIImage {
        let w = 640, h = max(1, Int(640 * roi.height / roi.width)), s = CGFloat(w) / roi.width
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return .empty() }
        ctx.scaleBy(x: s, y: s); ctx.translateBy(x: -roi.minX, y: -roi.minY)
        func fill(_ pts: [CGPoint], _ gray: CGFloat, grow: CGFloat = 1) {
            guard pts.count > 2 else { return }
            let c = pts.center
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            ctx.addPath(.smooth(pts.map { CGPoint(x: c.x + ($0.x - c.x) * grow, y: c.y + ($0.y - c.y) * grow) })); ctx.fillPath()
        }
        func disc(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ gray: CGFloat) {
            ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: atan2(right.dy, right.dx))
            ctx.setFillColor(CGColor(gray: gray, alpha: 1)); ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)); ctx.restoreGState()
        }
        let eyes = [map.leftEye, map.rightEye].map { px($0) }
        var feather = width * 0.012
        switch name {
        case "skin":
            // Landmarks stop at the brows, so the forehead is carried up along the face axis.
            let jaw = px(map.contour), brows = px(map.leftBrow + map.rightBrow).center, chin = jaw.min { dot($0, up) < dot($1, up) } ?? jaw[0]
            let rise = (dot(brows, up) - dot(chin, up)) * 0.48
            let a = jaw.first!, b = jaw.last!
            let top = stride(from: 0.0, through: 1.0, by: 0.25).map { t -> CGPoint in
                let base = CGPoint(x: b.x + (a.x - b.x) * t, y: b.y + (a.y - b.y) * t), lift = rise * (0.45 + 0.75 * sin(.pi * t))
                return CGPoint(x: base.x + up.dx * lift, y: base.y + up.dy * lift)
            }
            fill(jaw + top, 1)
            eyes.forEach { fill($0, 0, grow: 1.35) }
            fill(px(map.leftBrow), 0, grow: 1.2); fill(px(map.rightBrow), 0, grow: 1.2); fill(px(map.outerLips), 0, grow: 1.1)
            feather = width * 0.03
        case "lips": fill(px(map.outerLips), 1); fill(px(map.innerLips), 0, grow: 0.92)
        case "teeth": fill(px(map.innerLips), 1, grow: 0.96)
        case "eyes": eyes.forEach { fill($0, 1, grow: 1.12) }; feather = width * 0.015
        case "iris":
            ctx.saveGState()
            let clip = CGMutablePath(); eyes.forEach { clip.addPath(.smooth($0)) }
            ctx.addPath(clip); ctx.clip()
            for (eye, pupil) in zip(eyes, [map.leftPupil, map.rightPupil]) { let r = eye.span(right) * 0.235; disc(px(pupil), r, r, 1); disc(px(pupil), r * 0.36, r * 0.36, 0.1) }
            ctx.restoreGState(); feather = width * 0.004
        case "lids":
            for (eye, brow) in zip(eyes, [map.leftBrow, map.rightBrow]) {
                let c = eye.center, gap = max(dot(px(brow).center, up) - dot(c, up), width * 0.04), w = eye.span(right)
                disc(CGPoint(x: c.x + up.dx * gap * 0.42, y: c.y + up.dy * gap * 0.42), w * 0.62, gap * 0.46, 0.85)
                fill(eye, 0)
            }
            feather = width * 0.022
        default:
            let mouth = px(map.outerLips).center
            for (eye, side) in zip(eyes, [-1.0, 1.0]) {
                let c = eye.center, m = CGPoint(x: c.x + (mouth.x - c.x) * 0.42, y: c.y + (mouth.y - c.y) * 0.52)
                disc(CGPoint(x: m.x + right.dx * width * 0.07 * side, y: m.y + right.dy * width * 0.07 * side), width * 0.13, width * 0.085, 0.9)
            }
            feather = width * 0.055
        }
        let image = CIImage(cgImage: ctx.makeImage()!, options: [.colorSpace: NSNull()]).placed(in: roi)
        return image.clampedToExtent().applyingGaussianBlur(sigma: feather).cropped(to: roi)
    }

    // MARK: Shape

    private struct Move { var at: CGPoint; var radius: CGFloat; var push = CGVector.zero; var scale = CGSize(width: 1, height: 1) }

    /// Displacement for the reshaping sliders, in fractions of the face width.
    func field(_ r: EditRecipe) -> CIImage? {
        var moves: [Move] = []
        func along(_ x: CGFloat, _ y: CGFloat) -> CGVector { CGVector(dx: (right.dx * x + up.dx * y) * width, dy: (right.dy * x + up.dy * y) * width) }
        func add(_ v: Double, _ make: (CGFloat) -> [Move]) { if abs(v) > 0.001 { moves += make(CGFloat(v)) } }
        let eyes = [map.leftEye, map.rightEye].map { px($0) }, lips = px(map.outerLips), nose = px(map.nose), jaw = px(map.contour)
        let chin = jaw.min { dot($0, up) < dot($1, up) } ?? jaw[0]
        func jawPoint(_ t: CGFloat) -> CGPoint { jaw[min(max(Int((CGFloat(jaw.count - 1) * t).rounded()), 0), jaw.count - 1)] }

        add(r["eyes.size"]) { v in eyes.map { Move(at: $0.center, radius: $0.span(right) * 1.15, scale: .init(width: 1 + 0.26 * v, height: 1 + 0.26 * v)) } }
        add(r["eyes.distance"]) { v in zip(eyes, [-1.0, 1.0]).map { Move(at: $0.0.center, radius: $0.0.span(right) * 1.5, push: along(0.045 * v * $0.1, 0)) } }
        add(r["nose.size"]) { v in [Move(at: nose.center, radius: nose.span(up) * 0.75, scale: .init(width: 1 + 0.30 * v, height: 1))] }
        add(r["nose.lift"]) { v in [Move(at: nose.min { dot($0, up) < dot($1, up) } ?? nose.center, radius: nose.span(up) * 0.7, push: along(0, 0.035 * v))] }
        add(r["lips.height"]) { v in [Move(at: lips.center, radius: lips.span(right) * 0.8, scale: .init(width: 1, height: 1 + 0.36 * v))] }
        add(r["lips.width"]) { v in [Move(at: lips.center, radius: lips.span(right) * 0.95, scale: .init(width: 1 + 0.24 * v, height: 1))] }
        add(r["face.chin"]) { v in [Move(at: chin, radius: width * 0.42, push: along(0, -0.05 * v))] }
        add(r["face.cheeks"]) { v in [(0.22, -1.0), (0.78, 1.0)].map { Move(at: jawPoint($0.0), radius: width * 0.36, push: along(0.042 * v * $0.1, 0)) } }
        add(r["face.angle"]) { v in [(0.34, -1.0), (0.66, 1.0)].map { Move(at: jawPoint($0.0), radius: width * 0.28, push: along(0.038 * v * $0.1, -0.010 * v)) } }
        guard !moves.isEmpty else { return nil }

        let n = 112, step = CGSize(width: roi.width / CGFloat(n), height: roi.height / CGFloat(n))
        var data = [Float](repeating: 0, count: n * n * 4)
        for m in moves {
            let r2 = m.radius * m.radius
            let x0 = max(0, Int((m.at.x - m.radius - roi.minX) / step.width)), x1 = min(n - 1, Int((m.at.x + m.radius - roi.minX) / step.width) + 1)
            let y0 = max(0, Int((m.at.y - m.radius - roi.minY) / step.height)), y1 = min(n - 1, Int((m.at.y + m.radius - roi.minY) / step.height) + 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let dx = roi.minX + (CGFloat(x) + 0.5) * step.width - m.at.x, dy = roi.minY + (CGFloat(y) + 0.5) * step.height - m.at.y
                    let q = 1 - (dx * dx + dy * dy) / r2
                    guard q > 0 else { continue }
                    let w = q * q, a = dx * right.dx + dy * right.dy, b = dx * up.dx + dy * up.dy
                    let sx = (1 / m.scale.width - 1) * a, sy = (1 / m.scale.height - 1) * b
                    let o = ((n - 1 - y) * n + x) * 4
                    data[o] += Float(w * (right.dx * sx + up.dx * sy - m.push.dx) / width)
                    data[o + 1] += Float(w * (right.dy * sx + up.dy * sy - m.push.dy) / width)
                }
            }
        }
        for i in stride(from: 3, to: data.count, by: 4) { data[i] = 1 }
        let image = CIImage(bitmapData: data.withUnsafeBytes { Data($0) }, bytesPerRow: n * 16, size: CGSize(width: n, height: n), format: .RGBAf, colorSpace: nil)
        return image.placed(in: roi)
    }
}

nonisolated enum Retouch {
    static let skinTools = ["smooth.amount", "matte.amount"]

    static func apply(_ r: EditRecipe, to photo: CIImage, analysis: Analysis) -> CIImage {
        let ids = ["smooth", "matte", "tan", "makeup", "eyes", "nose", "lips", "teeth", "face"]
        guard !analysis.faces.isEmpty, r.values.keys.contains(where: { k in ids.contains { k.hasPrefix($0 + ".") } }) || ids.contains(where: { r.choices[$0] != nil }) else { return photo }
        var img = photo
        let e = photo.extent
        for face in analysis.regions(for: e.size) {
            let roi = face.roi.intersection(e)
            guard !roi.isEmpty else { continue }
            img = paint(r, face, img, roi, analysis)
            if let field = face.field(r) {
                let reach = face.width * 0.35
                img = Kernel.warp.apply(extent: e, roiCallback: { i, q in i == 0 ? q.insetBy(dx: -reach, dy: -reach) : q },
                                        arguments: [img.clampedToExtent(), field, face.width])!.replacing(roi, in: img)
            }
        }
        return img
    }

    private static func paint(_ r: EditRecipe, _ face: FaceRegion, _ input: CIImage, _ roi: CGRect, _ analysis: Analysis) -> CIImage {
        var img = input
        let e = input.extent, w = face.width
        func option(_ tool: String) -> String? { ContentPack.shared.tool(tool)?.options?.first { $0.id == r.choices[tool] }?.color }
        func brush(_ mask: String, _ mode: Double, color: String = "#FFFFFF", _ amount: Double) {
            guard amount > 0 else { return }
            let soft = mode == 4 ? img.soft(w * 0.012) : img
            img = Kernel.paint.apply(extent: e, arguments: [img, soft, face.mask(mask), RGB(color).vector, CIVector(x: amount, y: mode)])!.replacing(roi, in: img)
        }
        let tan = option("tan"), smooth = r["smooth.amount"], matte = r["matte.amount"]
        if smooth > 0 || matte > 0 || tan != nil {
            if smooth > 0 || matte > 0 {
                let reach = w * 0.05
                let low = Kernel.surface.apply(extent: e, roiCallback: { _, q in q.insetBy(dx: -reach, dy: -reach) }, arguments: [img.clampedToExtent(), reach, 0.16])!
                img = Kernel.skin.apply(extent: e, arguments: [img, low, img.soft(w * 0.006), face.mask("skin"), CIVector(x: smooth, y: matte, z: r["matte.detail"], w: 0), RGB("#FFFFFF").vector])!.replacing(roi, in: img)
            }
            // A tan covers all visible skin, not only the face.
            var mask = face.mask("skin")
            if tan != nil, let body = analysis.subject { mask = mask.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: body.placed(in: e)]).cropped(to: e) }
            if let tan { img = Kernel.skin.apply(extent: e, arguments: [img, img.soft(w * 0.03), img, mask, CIVector(x: 0, y: 0, z: 0, w: r["tan.amount"]), RGB(tan).vector])! }
        }
        brush("eyes", 4, r["eyes.detail"] * 0.8)
        if let iris = option("eyes") { brush("iris", 1, color: iris, r["eyes.tint"]) }
        brush("teeth", 2, r["teeth.amount"])
        if let look = r.choices["makeup"], let color = option("makeup") {
            let t = r["makeup.amount"]
            let set: (lid: String, lid2: Double, cheek: String, cheek2: Double) = switch look {
            case "bare": ("#C79C86", 0.25, "#E8A090", 0.35)
            case "rosy": ("#D9A0A0", 0.35, "#F07C8C", 0.55)
            case "peachy": ("#E0A070", 0.40, "#FF9A70", 0.55)
            case "classic": ("#B08D78", 0.30, "#E88880", 0.35)
            case "plum": ("#7A4A68", 0.55, "#C86A88", 0.45)
            default: ("#3A3234", 0.75, "#C88878", 0.30)
            }
            brush("lids", 0, color: set.lid, set.lid2 * t)
            brush("cheeks", 3, color: set.cheek, set.cheek2 * t)
            brush("lips", 0, color: color, 0.85 * t)
        }
        return img
    }
}

private nonisolated extension CIImage {
    /// Swaps in part of an edited copy. Kernels must be given the whole extent and cropped afterwards:
    /// a smaller extent makes Core Image load only that part of `base` and smear it over the rest.
    func replacing(_ part: CGRect, in base: CIImage) -> CIImage { cropped(to: part).composited(over: base).cropped(to: base.extent) }
}

private nonisolated func dot(_ p: CGPoint, _ v: CGVector) -> CGFloat { p.x * v.dx + p.y * v.dy }

private nonisolated extension Array where Element == CGPoint {
    var center: CGPoint { CGPoint(x: map(\.x).reduce(0, +) / CGFloat(Swift.max(count, 1)), y: map(\.y).reduce(0, +) / CGFloat(Swift.max(count, 1))) }
    func span(_ axis: CGVector) -> CGFloat { let d = map { $0.x * axis.dx + $0.y * axis.dy }; return Swift.max((d.max() ?? 0) - (d.min() ?? 0), 1) }
}

private nonisolated extension CGPath {
    /// Closed curve that passes near every point without corners.
    static func smooth(_ p: [CGPoint]) -> CGPath {
        let path = CGMutablePath(), n = p.count
        guard n > 2 else { return path }
        func mid(_ i: Int) -> CGPoint { let a = p[i % n], b = p[(i + 1) % n]; return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        path.move(to: mid(0))
        for i in 1...n { path.addQuadCurve(to: mid(i), control: p[i % n]) }
        path.closeSubpath()
        return path
    }
}
