import CoreImage
import CoreImage.CIFilterBuiltins

/// New light for an existing photo. The subject mask is rounded into a soft relief, and the relief
/// decides which parts face the lamp. It runs on the phone and invents no pixels.
nonisolated enum Relight {
    static func scene(_ s: SceneSpec, amount: Double, to photo: CIImage, subject: CIImage?) -> CIImage {
        guard amount > 0.001 else { return photo }
        let e = photo.extent, u = photo.unit
        let mask = subject.map { $0.placed(in: e).soft(u * 0.8) }
        var out = LUT.filter(s.back, photo)
        if let sky = s.sky {
            out = Kernel.sky.apply(extent: e, arguments: [out, mask ?? .gray(0, e), RGB(sky[0]).vector, RGB(sky[1]).vector, CIVector(x: e.minY, y: e.height, z: 1, w: 0)])!
        }
        if let mask {
            if let drop = s.backdrop { out = backdrop(drop, e, mask: mask) }
            out = Kernel.blend.apply(extent: e, arguments: [LUT.filter(s.front, photo), out, mask, 1.0])!
        }
        let l = s.light
        out = light(out, photo: photo, mask: mask, dir: l.dir, soft: l.soft, color: RGB(l.color), power: l.power * (mask == nil ? 0.45 : 1), rim: mask == nil ? 0 : l.rim ?? 0, pattern: l.pattern ?? 0, dim: l.dim ?? 0)
        if let side = l.side {
            let c = RGB(l.color)
            out = Kernel.sideLight.apply(extent: e, arguments: [out, CIVector(x: l.dir[0], y: l.dir[1], z: 0.55, w: side * 0.55), CIVector(x: c.r, y: c.g, z: c.b, w: 0), CIVector(x: e.midX, y: e.midY, z: e.width / 2, w: e.height / 2)])!
        }
        if let glow = s.glow {
            let bright = Kernel.highlights.apply(extent: e, arguments: [out, 0.62, 0.25])!
            out = Kernel.addLight.apply(extent: e, arguments: [out, bright.soft(u * 30), RGB(l.color).vector, glow * 0.8])!
        }
        if let mist = s.mist { out = Kernel.mist.apply(extent: e, arguments: [out, out.soft(u * 24), mist])! }
        if let grain = s.grain { out = Kernel.grain.apply(extent: e, arguments: [out, CIVector(x: grain, y: u * 1.4, z: 5, w: 0.5)])! }
        return out.mixed(over: photo, amount)
    }

    static func studio(_ r: EditRecipe, to photo: CIImage, subject: CIImage?) -> CIImage {
        guard let setup = r.choices["studio"], r["studio.amount"] > 0 else { return photo }
        let turn = r["studio.direction"] * .pi, warmth = r["studio.temperature"], soft = r["studio.softness"], power = r["studio.amount"]
        let mask = subject.map { $0.placed(in: photo.extent).soft(photo.unit * 0.8) }
        func dir(_ x: Double, _ y: Double, _ z: Double) -> [Double] { [x * cos(turn) + y * sin(turn), y * cos(turn) - x * sin(turn), z] }
        let white = RGB(warmth >= 0 ? mix("#FFF8EE", "#FFB25A", warmth) : mix("#FFF8EE", "#8FB8FF", -warmth))
        func pass(_ img: CIImage, _ d: [Double], _ c: RGB, _ p: Double = 1, soft s: Double? = nil, rim: Double = 0.3, pattern: Int = 0, dim: Double = 0.1) -> CIImage {
            light(img, photo: photo, mask: mask, dir: d, soft: s ?? soft, color: c, power: p * power, rim: rim, pattern: pattern, dim: dim * power)
        }
        switch setup {
        case "rim": return pass(photo, dir(0.9, 0.35, 0.02), white, 0.8, rim: 1.6, dim: 0.35)
        case "split": return pass(photo, dir(1, 0.05, 0.02), white, 1.1, soft: soft * 0.4, rim: 0.5, dim: 0.3)
        case "top": return pass(photo, dir(0.05, 1, 0.3), white, 1, rim: 0.5, dim: 0.25)
        case "window": return pass(photo, dir(-0.75, 0.4, 0.55), white, 1, rim: 0.2, pattern: 1, dim: 0.2)
        case "duo":
            let first = pass(photo, dir(-0.95, 0.15, 0.2), RGB("#3F6BFF"), 0.75, rim: 1.1, dim: 0.35)
            return pass(first, dir(0.95, 0.15, 0.2), RGB("#FF3F8E"), 0.75, rim: 1.1, dim: 0)
        default: return pass(photo, dir(0.7, 0.5, 0.5), white)
        }
    }

    /// Blurs by distance from the plane of focus. Portrait photos carry real depth; others use the
    /// subject mask and the usual lie of the ground.
    static func refocus(_ r: EditRecipe, to photo: CIImage, analysis: Analysis) -> CIImage {
        let t = r["refocus.blur"]
        guard t > 0 else { return photo }
        let e = photo.extent, u = photo.unit
        let mask = analysis.subject?.placed(in: e) ?? .gray(0, e)
        let depth = analysis.depth?.placed(in: e)
        let amount = Kernel.focus.apply(extent: e, arguments: [mask, depth ?? .gray(0, e), CIVector(x: r["refocus.point"], y: r["refocus.range"], z: e.minY, w: e.height), depth == nil ? 0.0 : 1.0])!.soft(u * 2)
        let radius = u * 26 * t
        func lens(_ image: CIImage) -> CIImage {
            image.applyingFilter("CIBokehBlur", parameters: ["inputRadius": radius, "inputRingAmount": 0.25, "inputRingSize": 0.12, "inputSoftness": 1.0])
        }
        // Blur the background without the subject in it, or its colours would leak out as a halo.
        let focusOnSubject = r["refocus.point"] > 0.6 && analysis.subject != nil
        let blurred: CIImage
        if focusOnSubject {
            let hole = Kernel.invert.apply(extent: e, arguments: [mask.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": u * 3]).cropped(to: e)])!
            let cut = CIFilter.blendWithMask()
            cut.inputImage = photo; cut.backgroundImage = CIImage.empty(); cut.maskImage = hole
            blurred = lens(cut.outputImage!.cropped(to: e)).unpremultiplyingAlpha().settingAlphaOne(in: e).composited(over: lens(photo.clampedToExtent())).cropped(to: e)
        } else {
            blurred = lens(photo.clampedToExtent()).cropped(to: e)
        }
        return Kernel.blend.apply(extent: e, arguments: [blurred, photo, amount, 1.0])!
    }

    private static func light(_ img: CIImage, photo: CIImage, mask: CIImage?, dir: [Double], soft: Double, color: RGB, power: Double, rim: Double, pattern: Int, dim: Double) -> CIImage {
        let e = img.extent, u = img.unit, m = mask ?? .gray(1, e)
        let volume = Kernel.volume.apply(extent: e, arguments: [m.soft(u * 14), m.soft(u * 48), m, photo.soft(u * 5)])!
        let reach = u * 8
        return Kernel.relight.apply(extent: e, roiCallback: { i, r in i == 0 ? r : r.insetBy(dx: -reach, dy: -reach) }, arguments: [
            img, volume.clampedToExtent(), CIVector(x: dir[0], y: dir[1], z: dir[2], w: soft), CIVector(x: color.r, y: color.g, z: color.b, w: power),
            CIVector(x: rim, y: Double(pattern), z: dim, w: u),
        ])!
    }

    private static func backdrop(_ colors: [String], _ e: CGRect, mask: CIImage) -> CIImage {
        let g = CIFilter.radialGradient(), u = max(e.width, e.height) / 1000
        g.center = CGPoint(x: e.midX - e.width * 0.12, y: e.midY + e.height * 0.12); g.radius0 = 0; g.radius1 = Float(max(e.width, e.height) * 0.8)
        g.color0 = RGB(colors[1]).ci; g.color1 = RGB(colors[0]).ci
        let shade = mask.transformed(by: .init(translationX: u * 26, y: -u * 14)).soft(u * 30)
        return Kernel.blend.apply(extent: e, arguments: [CIImage(color: RGB("#4A443C").ci).cropped(to: e), g.outputImage!.cropped(to: e), shade, 0.4])!
    }

    private static func mix(_ a: String, _ b: String, _ t: Double) -> String {
        let x = RGB(a), y = RGB(b), f = { (p: Double, q: Double) in Int(((p + (q - p) * min(max(t, 0), 1)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", f(x.r, y.r), f(x.g, y.g), f(x.b, y.b))
    }
}
