import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

/// A decoded picture and everything known about it. The image always starts at the origin.
nonisolated struct RenderSource: @unchecked Sendable {
    var image: CIImage
    var analysis = Analysis.empty
    var date: Date = .now
    /// Seconds into the clip, so grain and snow move.
    var time = 0.0
    var isVideo = false
    var patches: [String: CIImage] = [:]
}

/// Turns a recipe into a picture.
///
/// Stages build a Core Image graph and nothing is computed until the graph is drawn. All sizes are
/// relative to the photo, so the on-screen preview and the full-size export match.
nonisolated enum Renderer {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    static let context = make(cache: true)
    /// Frames of a clip are never reused, so caching them would only waste memory.
    static let videoContext = make(cache: false)
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    private static func make(cache: Bool) -> CIContext {
        let options: [CIContextOption: Any] = [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: cache, .name: "EstiCraft"]
        return device.map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }

    static func render(_ source: RenderSource, _ recipe: EditRecipe) -> CIImage {
        var img = source.image
        for patch in recipe.patches {
            guard let p = source.patches[patch.file] else { continue }
            let e = source.image.extent, r = patch.rect
            img = p.placed(in: CGRect(x: r.minX * e.width, y: (1 - r.maxY) * e.height, width: r.width * e.width, height: r.height * e.height)).composited(over: img).cropped(to: e)
        }
        let camera = recipe.camera.flatMap { use in ContentPack.shared.look(use.id).map { ($0, use) } }
        if !source.isVideo {
            img = Retouch.apply(recipe, to: img, analysis: source.analysis)
            if let use = recipe.scene, let scene = ContentPack.shared.scene(use.id) {
                img = Relight.scene(scene, amount: use.amounts["amount"] ?? 1, to: img, subject: source.analysis.subject)
            }
            img = Relight.studio(recipe, to: img, subject: source.analysis.subject)
            img = Relight.refocus(recipe, to: img, analysis: source.analysis)
        }
        let geometry = Geometry(recipe.crop, size: img.extent.size)
        img = geometry.apply(img)
        let subject = source.analysis.subject.map { geometry.apply($0.placed(in: source.image.extent)) }

        img = tone(recipe, img)
        if let use = recipe.look, let look = ContentPack.shared.look(use.id) {
            img = LUT.filter(look.grade, img).mixed(over: img, use.amounts["filter"] ?? 1)
        }
        let parts = CameraParts(camera?.0, camera?.1)
        if let look = camera?.0 { img = LUT.filter(look.grade, img).mixed(over: img, parts["filter"]) }
        img = effects(recipe, parts, img, subject: subject, time: source.isVideo ? source.time : 0)

        for layer in recipe.texts {
            guard let art = caption(layer, on: img.extent) else { continue }
            let over = art.composited(over: img).cropped(to: img.extent)
            if layer.behindSubject, let subject {
                img = Kernel.blend.apply(extent: img.extent, arguments: [img, over, subject, 1.0])!
            } else {
                img = over
            }
        }
        if let style = recipe.choices["date"] ?? parts.option("date"), let stamp = DateStamp.image(style, date: source.date, short: min(img.extent.width, img.extent.height)) {
            let s = min(img.extent.width, img.extent.height)
            img = CIImage(cgImage: stamp).transformed(by: .init(translationX: img.extent.maxX - CGFloat(stamp.width) - s * 0.035, y: s * 0.03)).composited(over: img).cropped(to: img.extent)
        }
        if let style = recipe.choices["borders"] {
            img = Borders.apply(style, size: recipe["borders.size"], average: source.analysis.average, to: img)
        } else if let style = parts.option("frame"), parts["frame"] > 0.01 {
            img = Borders.apply(style, size: parts["frame"], average: source.analysis.average, to: img)
        }
        return img
    }

    static func cgImage(_ image: CIImage, colorSpace: CGColorSpace = p3, context: CIContext = context) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: colorSpace)
    }

    // MARK: Light and colour

    private static func tone(_ r: EditRecipe, _ input: CIImage) -> CIImage {
        var img = input
        let u = img.unit
        if r["dehaze.amount"] > 0 {
            let veil = Kernel.darkest.apply(extent: img.extent, arguments: [img])!.soft(u * 22)
            img = Kernel.dehaze.apply(extent: img.extent, arguments: [img, veil, r["dehaze.amount"]])!
        }
        let ids = ["exposure", "brightness", "contrast", "black", "highlights", "shadows", "fade", "whiten", "temperature", "tint", "saturation", "vibrance"]
        if ids.contains(where: { r.values[$0] != nil }) {
            let guide = r["highlights"] == 0 && r["shadows"] == 0 ? img : img.soft(u * 16)
            img = Kernel.tone.apply(extent: img.extent, arguments: [
                img, guide,
                CIVector(x: r["exposure"] * 2, y: r["brightness"], z: r["contrast"], w: r["black"]),
                CIVector(x: r["highlights"], y: r["shadows"], z: r["fade"], w: r["whiten"]),
                CIVector(x: r["temperature"], y: r["tint"], z: r["saturation"], w: r["vibrance"]),
            ])!
        }
        return detail(img, sharpen: r["sharpen"], clarity: r["clarity"], brilliance: r["brilliance"])
    }

    private static func detail(_ img: CIImage, sharpen: Double, clarity: Double, brilliance: Double) -> CIImage {
        guard sharpen != 0 || clarity != 0 || brilliance != 0 else { return img }
        let u = img.unit
        return Kernel.detail.apply(extent: img.extent, arguments: [
            img, sharpen == 0 ? img : img.soft(u * 0.9), clarity == 0 && brilliance == 0 ? img : img.soft(u * 26), CIVector(x: sharpen, y: clarity, z: brilliance),
        ])!
    }

    // MARK: Effects

    private static func effects(_ r: EditRecipe, _ cam: CameraParts, _ input: CIImage, subject: CIImage?, time: Double) -> CIImage {
        var img = input
        let e = img.extent, u = img.unit
        let center = CGPoint(x: e.midX, y: e.midY), frame = CIVector(x: e.midX, y: e.midY, z: e.width / 2, w: e.height / 2)
        /// The person's slider and the camera's own setting add up without passing 1.
        func amount(_ id: String, _ part: String) -> Double { 1 - (1 - r[id]) * (1 - cam[part]) }

        if r["specks.threshold"] > 0 {
            let radius = u * (1 + r["specks.radius"] * 4)
            let median = img.clampedToExtent().transformed(by: .init(scaleX: 1 / radius, y: 1 / radius)).applyingFilter("CIMedianFilter")
                .transformed(by: .init(scaleX: radius, y: radius)).cropped(to: e)
            img = Kernel.dust.apply(extent: e, arguments: [img, median, r["specks.threshold"]])!
        }
        if cam["flash"] > 0 { img = flash(img, cam["flash"], subject: subject) }
        img = detail(img, sharpen: cam["sharpen"], clarity: 0, brilliance: 0)
        if cam["fade"] > 0 {
            img = Kernel.tone.apply(extent: e, arguments: [img, img, CIVector(x: 0, y: 0, z: 0, w: 0), CIVector(x: 0, y: 0, z: cam["fade"], w: 0), CIVector(x: 0, y: 0, z: 0, w: 0)])!
        }

        if let kind = r.choices["blur"] { img = blur(kind, r["blur.amount"], img) }
        if cam["edges"] > 0 { img = blur("edges", cam["edges"], img) }
        if cam["blur"] > 0 { img = img.soft(u * 2.6 * cam["blur"]) }

        let mist = amount("mist.amount", "mist")
        if mist > 0 { img = Kernel.mist.apply(extent: e, arguments: [img, img.soft(u * 24), mist])! }
        let halation = amount("halation.amount", "halation")
        if halation > 0 {
            let own = r["halation.amount"] > 0
            img = Self.halation(img, halation, range: own ? r["halation.range"] : 0.1, spread: own ? r["halation.blur"] : 0.2,
                                hue: r["halation.hue"], glow: own ? r["halation.glow"] : 0.2)
        }
        if r["glow.amount"] > 0 {
            let light = Kernel.encode.apply(extent: e, arguments: [img])!.soft(min(e.width, e.height) * 0.0465)
            img = Kernel.glow.apply(extent: e, arguments: [img, light, r["glow.amount"]])!
        }
        if let kind = r.choices["stars"] { img = stars(kind, r["stars.amount"], img) }
        if r["rays.amount"] > 0 {
            let a = r["rays.angle"] * .pi, reach = hypot(e.width, e.height) * 0.56
            let from = CGPoint(x: center.x + cos(2.36 - a) * reach, y: center.y + sin(2.36 - a) * reach)
            img = Kernel.rays.apply(extent: e, arguments: [img, CIVector(x: from.x, y: from.y, z: atan2(center.y - from.y, center.x - from.x), w: r["rays.amount"]), CIVector(x: 3.7 + time * 0.12, y: u)])!
        }
        let prism = amount("prism.amount", "fringe")
        if prism > 0 {
            let reach = u * 30
            // The kernel also reads a faint copy of the photo, turned by 0.09 and scaled by 0.86.
            img = Kernel.prism.apply(extent: e, roiCallback: { _, r in r.union(turned(r, about: center, by: [-0.09, 0.09], scale: 0.86)).insetBy(dx: -reach, dy: -reach) },
                                     arguments: [img.clampedToExtent(), CIVector(x: center.x, y: center.y, z: r["prism.angle"] * .pi, w: prism * (r["prism.amount"] > 0 ? 1 : 0.5)), u])!
        }
        let vintage = amount("vintage.amount", "vintage")
        if vintage > 0 { img = Kernel.vintage.apply(extent: e, arguments: [img, vintage, frame])! }
        let vignette = r["vignette.amount"] >= 0 ? amount("vignette.amount", "vignette") : r["vignette.amount"]
        if vignette != 0 { img = Kernel.vignette.apply(extent: e, arguments: [img, frame, vignette])! }

        if let kind = cam.option("leak"), cam["leak"] > 0 { img = texture(kind, cam["leak"], img, time: time) }
        if let kind = cam.option("dust"), cam["dust"] > 0 { img = texture(kind, cam["dust"], img, time: time) }
        if let kind = r.choices["textures"] { img = texture(kind, r["textures.amount"], img, time: time) }

        let grain = amount("grain.amount", "grain")
        if grain > 0 {
            let size = u * (0.45 + (r["grain.amount"] > 0 ? r["grain.scale"] : 0.35) * 2.6)
            img = Kernel.grain.apply(extent: e, arguments: [img, CIVector(x: grain, y: size, z: (time * 24).rounded().truncatingRemainder(dividingBy: 97), w: 0.5)])!
        }
        return img
    }

    private static func flash(_ img: CIImage, _ t: Double, subject: CIImage?) -> CIImage {
        let e = img.extent
        let falloff = CIFilter.radialGradient()
        falloff.center = CGPoint(x: e.midX, y: e.midY + e.height * 0.04)
        falloff.radius0 = Float(min(e.width, e.height) * 0.18); falloff.radius1 = Float(max(e.width, e.height) * 0.72)
        falloff.color0 = .white; falloff.color1 = .black
        var pool = falloff.outputImage!.cropped(to: e)
        if let subject { pool = subject.mixed(over: pool, 0.6) }
        func expose(_ ev: Double, _ contrast: Double) -> CIImage {
            Kernel.tone.apply(extent: e, arguments: [img, img, CIVector(x: ev, y: 0, z: contrast, w: 0), CIVector(x: 0, y: 0, z: 0, w: 0), CIVector(x: -0.05 * t, y: 0, z: 0, w: 0)])!
        }
        return Kernel.blend.apply(extent: e, arguments: [expose(0.42 * t, 0.12 * t), expose(-1.35 * t, 0), pool, 1.0])!
    }

    private static func blur(_ kind: String, _ t: Double, _ img: CIImage) -> CIImage {
        let e = img.extent, u = img.unit, center = CGPoint(x: e.midX, y: e.midY), source = img.clampedToExtent()
        switch kind {
        case "spin":
            let angle = t * 0.5
            return Kernel.spin.apply(extent: e, roiCallback: { _, r in turned(r, about: center, by: [-0.5, -0.25, 0, 0.25, 0.5].map { $0 * angle }).insetBy(dx: -u * 6, dy: -u * 6) },
                                     arguments: [source, CIVector(cgPoint: center), angle])!
        case "zoom":
            return source.applyingFilter("CIZoomBlur", parameters: ["inputCenter": CIVector(cgPoint: center), "inputAmount": 34 * t]).cropped(to: e)
        case "motion":
            return source.applyingFilter("CIMotionBlur", parameters: ["inputRadius": u * 45 * t, "inputAngle": 0.12]).cropped(to: e)
        case "edges":
            let mask = CIFilter.radialGradient()
            mask.center = center; mask.radius0 = Float(u * 210); mask.radius1 = Float(u * 560); mask.color0 = .black; mask.color1 = .white
            return Kernel.blend.apply(extent: e, arguments: [img.soft(u * 18 * t), img, mask.outputImage!.cropped(to: e), 1.0])!
        default:
            return img.soft(u * 22 * t)
        }
    }

    /// The box around a rectangle after turning it by each of the angles.
    private static func turned(_ r: CGRect, about c: CGPoint, by angles: [Double], scale: CGFloat = 1) -> CGRect {
        angles.reduce(CGRect.null) { box, a in
            box.union(r.applying(CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(.init(rotationAngle: a)).concatenating(.init(scaleX: scale, y: scale)).concatenating(.init(translationX: c.x, y: c.y))))
        }
    }

    /// A red to orange ring around bright areas and a neutral glow around the brightest. Every number is
    /// fitted to twenty finished examples (a portrait and a colour chart at Range and Spread 0, 10 and 100,
    /// Hue 0, 50 and 100, Glow 0, 30 and 100). Range lowers what counts as bright; Spread widens the blur
    /// and softens the step to near-white.
    private static func halation(_ img: CIImage, _ t: Double, range: Double, spread: Double, hue: Double, glow: Double) -> CIImage {
        let e = img.extent, short = min(e.width, e.height), angle = max(hue, 0) * 6
        let light = Kernel.halationLight.apply(extent: e, arguments: [
            img, 0.6175 - 0.385 * range, 0.920 - 0.769 * range - 0.179 * spread, 0.998 - 0.472 * range + 0.061 * spread, (4.46 - 0.90 * range) * t,
        ])!
        return Kernel.halation.apply(extent: e, arguments: [
            img, light.soft(short * (0.0085 + 0.0217 * spread)), glow > 0 ? light.soft(short * (0.0152 + 0.0109 * glow)) : light,
            t, glow > 0 ? (2.38 - 0.70 * range) * pow(glow, 0.367) : 0, 0.97 - 0.425 * range, CIVector(x: cos(angle), y: sin(angle)),
        ])!
    }

    private static func stars(_ kind: String, _ t: Double, _ img: CIImage) -> CIImage {
        let e = img.extent, u = img.unit
        let angles: [Double] = ["cross": [0, 90], "diagonal": [45, 135], "six": [30, 90, 150], "eight": [0, 45, 90, 135], "streak": [0]][kind] ?? [0, 90]
        let spots = Kernel.highlights.apply(extent: e, arguments: [img, 0.93, 0.05])!
        let length = u * (kind == "streak" ? 95 : 48)
        return angles.reduce(img) { out, angle in
            let ray = spots.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": length, "inputAngle": angle * .pi / 180]).cropped(to: e)
            return Kernel.addLight.apply(extent: e, arguments: [out, ray, CIVector(x: 1, y: 0.96, z: kind == "streak" ? 1.15 : 0.90), t * (kind == "streak" ? 4.5 : 3.2)])!
        }
    }

    private static let families = ["dust", "scratch", "fold", "ink", "plastic", "leak", "snow"]

    private static func texture(_ option: String, _ t: Double, _ img: CIImage, time: Double) -> CIImage {
        let name = option.trimmingCharacters(in: .decimalDigits), variant = (Int(option.dropFirst(name.count)) ?? 1) - 1
        guard let family = families.firstIndex(of: name) else { return img }
        let e = img.extent, u = img.unit
        // Dust and scratches jump from frame to frame, as they do in a projector.
        let seed = Double(variant) * 3.3 + 1 + (family < 2 ? (time * 12).rounded().truncatingRemainder(dividingBy: 53) : 0)
        return Kernel.texture.apply(extent: e, arguments: [img, CIVector(x: Double(family), y: Double(variant), z: seed, w: t), CIVector(x: e.width / u, y: e.height / u, z: u, w: time)])!
    }

    private static func caption(_ layer: TextLayer, on e: CGRect) -> CIImage? {
        guard let art = TextRaster.image(layer, short: min(e.width, e.height), wrap: e.width * 0.94) else { return nil }
        let size = CGSize(width: art.width, height: art.height)
        let place = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(.init(rotationAngle: -layer.rotation * .pi / 180))
            .concatenating(.init(translationX: e.minX + layer.center.x * e.width, y: e.minY + (1 - layer.center.y) * e.height))
        let image = CIImage(cgImage: art).transformed(by: place)
        return layer.opacity >= 1 ? image : image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: layer.opacity)])
    }
}

/// Built-in effects of the camera in use, after the person's changes.
nonisolated struct CameraParts {
    private var amounts: [String: Double] = [:]
    private var options: [String: String] = [:]

    init(_ look: Look?, _ use: LookUse?) {
        for part in look?.parts ?? [] {
            amounts[part.id] = use?.amounts[part.id] ?? part.amount
            if let option = part.option, amounts[part.id]! > 0.01 { options[part.id] = option }
        }
    }

    subscript(id: String) -> Double { amounts[id] ?? 0 }
    func option(_ id: String) -> String? { options[id] }
}

/// Crop, turn, flip and straighten as one transform, shared by the photo and its masks.
nonisolated struct Geometry {
    private let crop: CropState
    private let source: CGSize

    init(_ crop: CropState, size: CGSize) { self.crop = crop; source = size }

    func apply(_ image: CIImage) -> CIImage {
        guard !crop.isIdentity else { return image }
        let f = crop.frameSize(source), scale = CropState.cover(f, degrees: crop.straighten)
        var t = CGAffineTransform(translationX: -source.width / 2, y: -source.height / 2)
            .concatenating(.init(rotationAngle: -CGFloat(crop.turns % 4) * .pi / 2))
            .concatenating(.init(scaleX: crop.flipH ? -1 : 1, y: crop.flipV ? -1 : 1))
            .concatenating(.init(rotationAngle: -crop.straighten * .pi / 180))
            .concatenating(.init(scaleX: scale, y: scale))
            .concatenating(.init(translationX: f.width / 2, y: f.height / 2))
        let out = crop.outputSize(source)
        t = t.concatenating(.init(translationX: -(crop.rect.minX * f.width).rounded(), y: -((1 - crop.rect.maxY) * f.height).rounded()))
        let turned = crop.straighten == 0 ? image : image.clampedToExtent()
        return turned.transformed(by: t, highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: out))
    }
}

// MARK: - Kernels

nonisolated enum Kernel {
    private static let library = try! Data(contentsOf: Bundle.main.url(forResource: "default", withExtension: "metallib")!)
    private static func color(_ name: String) -> CIColorKernel { try! CIColorKernel(functionName: name, fromMetalLibraryData: library) }
    private static func general(_ name: String) -> CIKernel { try! CIKernel(functionName: name, fromMetalLibraryData: library) }

    static let tone = color("ecTone"), detail = color("ecDetail"), darkest = color("ecDarkest"), dehaze = color("ecDehaze")
    static let highlights = color("ecHighlights"), addLight = color("ecAddLight"), mist = color("ecMist")
    static let encode = color("ecEncode"), glow = color("ecGlow"), halationLight = color("ecHalationLight"), halation = color("ecHalation")
    static let grain = color("ecGrain"), vignette = color("ecVignette"), vintage = color("ecVintage"), rays = color("ecRays")
    static let texture = color("ecTexture"), dust = color("ecDust"), skin = color("ecSkin"), paint = color("ecPaint")
    static let volume = color("ecVolume"), sideLight = color("ecSideLight"), sky = color("ecSky"), focus = color("ecFocus")
    static let invert = color("ecInvert"), blend = color("ecBlend")
    static let prism = general("ecPrism"), spin = general("ecSpin"), surface = general("ecSurface"), warp = general("ecWarp"), relight = general("ecRelight")
}

nonisolated extension CIImage {
    /// A thousandth of the longest side.
    var unit: CGFloat { max(extent.width, extent.height) / 1000 }

    func soft(_ sigma: CGFloat) -> CIImage {
        guard sigma >= 0.15 else { return self }
        return reduced(for: sigma, enough: 8) { $0.clampedToExtent().applyingGaussianBlur(sigma: $1).cropped(to: $0.extent) }
    }

    /// Runs a blur on a smaller copy when its radius is larger than `enough`. The blur hides the lost
    /// detail, and a 48-megapixel photo would otherwise need more memory than the phone's GPU has.
    func reduced(for radius: CGFloat, enough: CGFloat, _ blur: (CIImage, CGFloat) -> CIImage) -> CIImage {
        let k = enough / radius, e = extent
        guard k < 0.7, !e.isInfinite, min(e.width, e.height) * k >= 8 else { return blur(self, radius) }
        let size = CGSize(width: (e.width * k).rounded(), height: (e.height * k).rounded())
        var small = clampedToExtent().transformed(by: .init(translationX: -e.minX, y: -e.minY))
            .transformed(by: .init(scaleX: size.width / e.width, y: size.height / e.height), highQualityDownsample: true)
            .cropped(to: CGRect(origin: .zero, size: size))
        // Drawn once here, or each tile of a large photo would work out most of the photo again.
        if e.width * e.height > 9_000_000, let drawn = Renderer.context.createCGImage(small, from: small.extent, format: .RGBAh, colorSpace: Renderer.linear, deferred: false) {
            small = CIImage(cgImage: drawn)
        }
        return blur(small, radius * k).clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: e.width / size.width, y: e.height / size.height).concatenating(.init(translationX: e.minX, y: e.minY)))
            .cropped(to: e)
    }

    func mixed(over base: CIImage, _ t: Double) -> CIImage {
        if t >= 0.999 { return self }
        if t <= 0.001 { return base }
        return applyingFilter("CIMix", parameters: [kCIInputBackgroundImageKey: base, "inputAmount": t]).cropped(to: base.extent)
    }

    func placed(in rect: CGRect) -> CIImage {
        guard extent.width > 0, extent.height > 0 else { return self }
        return transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(.init(scaleX: rect.width / extent.width, y: rect.height / extent.height))
            .concatenating(.init(translationX: rect.minX, y: rect.minY)))
    }

    static func gray(_ value: CGFloat, _ extent: CGRect) -> CIImage { CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: extent) }
}
