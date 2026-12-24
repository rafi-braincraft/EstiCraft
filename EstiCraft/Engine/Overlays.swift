import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - Captions

/// Draws a caption once and keeps the bitmap, so moving or rotating it costs nothing.
nonisolated enum TextRaster {
    private struct Key: Hashable { var layer: TextLayer; var px: Int; var wrap: Int }
    private static let cache = Locked<[Key: CGImage]>([:])

    static func image(_ layer: TextLayer, short: CGFloat, wrap: CGFloat) -> CGImage? {
        let px = max(6, layer.size * layer.scale * short)
        var content = layer
        content.id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        content.center = .zero; content.rotation = 0; content.scale = 1; content.opacity = 1; content.behindSubject = false
        let key = Key(layer: content, px: Int(px.rounded()), wrap: Int(wrap.rounded()))
        if let hit = cache.withLock({ $0[key] }) { return hit }
        guard let made = draw(content, px: px, wrap: wrap) else { return nil }
        cache.withLock { if $0.count > 40 { $0.removeAll() }; $0[key] = made }
        return made
    }

    private static func draw(_ layer: TextLayer, px: CGFloat, wrap: CGFloat) -> CGImage? {
        let text = layer.text.isEmpty ? " " : layer.text
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = [.left: .left, .center: .center, .right: .right][layer.align]!
        paragraph.lineHeightMultiple = max(0.6, 1 + layer.leading * 0.7)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: Fonts.style(layer.font).font(px), .kern: layer.tracking * px, .paragraphStyle: paragraph,
            .foregroundColor: UIColor(cgColor: RGB(layer.color).cg),
        ]
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let bounds = (text as NSString).boundingRect(with: CGSize(width: max(wrap, px * 2), height: .greatestFiniteMagnitude), options: options, attributes: attributes, context: nil)
        let pad = px * (0.35 + (layer.shadow == nil ? 0 : 0.25 + layer.shadowBlur * 0.5 + layer.shadowDistance * 0.4))
        let body = CGRect(x: pad, y: pad, width: ceil(bounds.width) + 2, height: ceil(bounds.height))
        let size = CGSize(width: body.width + pad * 2, height: body.height + pad * 2)
        guard size.width < 9000, size.height < 9000 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false; format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            if let shadow = layer.shadow {
                let d = px * layer.shadowDistance * 0.4
                ctx.setShadow(offset: CGSize(width: d, height: d), blur: px * layer.shadowBlur * 0.6,
                              color: RGB(shadow).cg.copy(alpha: layer.shadowOpacity))
            }
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let box = layer.box {
                let r = body.insetBy(dx: -px * 0.28, dy: -px * 0.12)
                UIColor(cgColor: RGB(box).cg).setFill()
                UIBezierPath(roundedRect: r, cornerRadius: min(r.width, r.height) / 2 * layer.boxCorner).fill()
            }
            if let outline = layer.outline {
                var stroke = attributes
                stroke[.strokeColor] = UIColor(cgColor: RGB(outline).cg)
                stroke[.strokeWidth] = layer.outlineWidth * 26
                (text as NSString).draw(with: body, options: options, attributes: stroke, context: nil)
            }
            attributes[.shadow] = nil
            (text as NSString).draw(with: body, options: options, attributes: attributes, context: nil)
            ctx.endTransparencyLayer()
        }.cgImage
    }
}

// MARK: - Date stamp

nonisolated enum DateStamp {
    static func image(_ style: String, date: Date, short: CGFloat) -> CGImage? {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let y = (parts.year ?? 2000) % 100, m = parts.month ?? 1, d = parts.day ?? 1
        let compact = String(format: "'%02d %2d %2d", y, m, d)
        let px = short * 0.042
        let (text, font, color, glow): (String, UIFont, String, Bool) = switch style {
        case "lcd": (compact, UIFont(name: "DBLCDTempBlack", size: px) ?? .monospacedDigitSystemFont(ofSize: px, weight: .bold), "#FFA23C", true)
        case "ember": (compact, UIFont(name: "DBLCDTempBlack", size: px) ?? .monospacedDigitSystemFont(ofSize: px, weight: .bold), "#FF4A2A", true)
        case "type": (date.formatted(.dateTime.day().month(.abbreviated).year()), UIFont(name: "AmericanTypewriter", size: px) ?? .systemFont(ofSize: px), "#F4F1E8", false)
        case "script": (date.formatted(.dateTime.day().month(.wide).year()), UIFont(name: "BradleyHandITCTT-Bold", size: px * 1.25) ?? .italicSystemFont(ofSize: px), "#FFFFFF", false)
        default: (String(format: "%02d.%02d.%02d", d, m, y), .monospacedSystemFont(ofSize: px * 0.8, weight: .medium), "#FFFFFF", false)
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: RGB(color).cg)]
        let bounds = (text as NSString).size(withAttributes: attributes), pad = px * 0.7
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false; format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: ceil(bounds.width + pad * 2), height: ceil(bounds.height + pad * 2)), format: format).image { c in
            if glow { c.cgContext.setShadow(offset: .zero, blur: px * 0.45, color: RGB(color).cg.copy(alpha: 0.85)) }
            else { c.cgContext.setShadow(offset: .zero, blur: px * 0.3, color: CGColor(gray: 0, alpha: 0.45)) }
            (text as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: attributes)
        }.cgImage
    }
}

// MARK: - Borders

nonisolated enum Borders {
    static func apply(_ style: String, size: Double, average: RGB, to image: CIImage) -> CIImage {
        let w = image.extent.width, h = image.extent.height, s = min(w, h), k = 0.35 + size * 1.3
        func mat(_ color: String, _ inset: CGFloat, top: CGFloat? = nil, bottom: CGFloat? = nil, _ photo: CIImage? = nil) -> CIImage {
            let side = (inset * s * k).rounded(), t = ((top ?? inset) * s * k).rounded(), b = ((bottom ?? inset) * s * k).rounded()
            let frame = CGRect(x: 0, y: 0, width: w + side * 2, height: h + t + b)
            return (photo ?? image).transformed(by: .init(translationX: side, y: b)).composited(over: CIImage(color: RGB(color).ci).cropped(to: frame)).cropped(to: frame)
        }
        switch style {
        case "white": return mat("#FFFFFF", 0.05)
        case "black": return mat("#0B0B0C", 0.05)
        case "cream": return mat("#F1E9DA", 0.055)
        case "sampled":
            let c = average
            return mat(String(format: "#%02X%02X%02X", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255)), 0.06)
        case "instant": return mat("#FAF8F3", 0.055, bottom: 0.19)
        case "wide": return mat("#FAF8F3", 0.085, top: 0.07, bottom: 0.17)
        case "rounded": return mat("#FFFFFF", 0.05, rounded(image, radius: s * 0.05 * k))
        case "gallery":
            let line = max(1, s * 0.004)
            let framed = image.composited(over: CIImage(color: RGB("#1A1A1A").ci).cropped(to: image.extent.insetBy(dx: -line, dy: -line)))
            return mat("#FFFFFF", 0.13, framed)
        case "keyline":
            return draw(over: image) { ctx, r in
                ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.95)); ctx.setLineWidth(max(1, r.width * 0.0035 + r.height * 0.0015))
                ctx.stroke(r.insetBy(dx: min(r.width, r.height) * 0.045 * k, dy: min(r.width, r.height) * 0.045 * k))
            }
        case "square": return pad(image, ratio: 1, margin: 0.03 * s * k)
        case "tall": return pad(image, ratio: 0.8, margin: 0.03 * s * k)
        case "rebate": return rough(image, gray: 0.03, k: k)
        case "deckle": return rough(image, gray: 0.98, k: k)
        case "film": return film(image, k: k)
        case "slide": return slide(image, k: k)
        default: return image
        }
    }

    /// Where the photo sits inside the framed picture: a unit rectangle with a top-left origin.
    static func photoRect(_ style: String?, photo: CGSize, framed: CGSize) -> CGRect {
        let above: [String: CGFloat] = ["instant": 0.055 / 0.245, "wide": 0.07 / 0.24]
        let w = photo.width / framed.width, h = photo.height / framed.height
        return CGRect(x: (1 - w) / 2, y: (1 - h) * (above[style ?? ""] ?? 0.5), width: w, height: h)
    }

    static func rounded(_ image: CIImage, radius: CGFloat) -> CIImage {
        let f = CIFilter.roundedRectangleGenerator()
        f.extent = image.extent; f.radius = Float(radius); f.color = .white
        return image.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: f.outputImage!]).cropped(to: image.extent)
    }

    private static func pad(_ image: CIImage, ratio: CGFloat, margin: CGFloat) -> CIImage {
        let w = image.extent.width + margin * 2, h = image.extent.height + margin * 2
        let size = w / h > ratio ? CGSize(width: w, height: w / ratio) : CGSize(width: h * ratio, height: h)
        let frame = CGRect(x: 0, y: 0, width: size.width.rounded(), height: size.height.rounded())
        return image.transformed(by: .init(translationX: ((frame.width - image.extent.width) / 2).rounded(), y: ((frame.height - image.extent.height) / 2).rounded()))
            .composited(over: CIImage(color: .white).cropped(to: frame)).cropped(to: frame)
    }

    /// Vector artwork drawn at a capped size and stretched over the photo.
    private static func draw(over image: CIImage, _ body: (CGContext, CGRect) -> Void) -> CIImage {
        let scale = min(1, 2200 / max(image.extent.width, image.extent.height))
        let size = CGSize(width: ceil(image.extent.width * scale), height: ceil(image.extent.height * scale))
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        body(ctx, CGRect(origin: .zero, size: size))
        return CIImage(cgImage: ctx.makeImage()!).placed(in: image.extent).composited(over: image).cropped(to: image.extent)
    }

    private static func rough(_ image: CIImage, gray: CGFloat, k: CGFloat) -> CIImage {
        draw(over: image) { ctx, r in
            let s = min(r.width, r.height), inset = s * 0.034 * k, step = max(2, s * 0.004), inner = r.insetBy(dx: inset, dy: inset), path = CGMutablePath()
            // Whole numbers of waves around the frame, so the edge closes without a notch.
            let waves: [(Double, Double, Double)] = gray < 0.5 ? [(5, 0.16, 0.4), (11, 0.13, 2.0), (23, 0.09, 4.1), (47, 0.05, 1.3)]
                : [(9, 0.12, 0.7), (31, 0.12, 2.9), (73, 0.12, 5.0), (131, 0.10, 1.1), (211, 0.08, 3.7)]
            let around = 2 * (inner.width + inner.height)
            var travelled = 0.0, points: [CGPoint] = []
            func wobble() -> CGFloat { defer { travelled += step }; return inset * waves.reduce(0) { $0 + $1.1 * sin(travelled / around * 2 * .pi * $1.0 + $1.2) } }
            for x in stride(from: inner.minX, to: inner.maxX, by: step) { points.append(CGPoint(x: x, y: inner.minY + wobble())) }
            for y in stride(from: inner.minY, to: inner.maxY, by: step) { points.append(CGPoint(x: inner.maxX - wobble(), y: y)) }
            for x in stride(from: inner.maxX, to: inner.minX, by: -step) { points.append(CGPoint(x: x, y: inner.maxY - wobble())) }
            for y in stride(from: inner.maxY, to: inner.minY, by: -step) { points.append(CGPoint(x: inner.minX + wobble(), y: y)) }
            path.addRect(r); path.addLines(between: points); path.closeSubpath()
            ctx.setFillColor(CGColor(gray: gray, alpha: 1)); ctx.addPath(path); ctx.fillPath(using: .evenOdd)
        }
    }

    private static func film(_ image: CIImage, k: CGFloat) -> CIImage {
        let band = (min(image.extent.width, image.extent.height) * 0.105 * k).rounded()
        let frame = CGRect(x: 0, y: 0, width: image.extent.width, height: image.extent.height + band * 2)
        let base = image.transformed(by: .init(translationX: 0, y: band)).composited(over: CIImage(color: RGB("#0E0C0B").ci).cropped(to: frame))
        return draw(over: base) { ctx, r in
            let b = r.height * band / frame.height, hole = CGSize(width: b * 0.36, height: b * 0.46), pitch = b * 0.74
            for y in [b * 0.12, r.height - b * 0.12 - hole.height] {
                for x in stride(from: pitch * 0.2, to: r.width, by: pitch) {
                    ctx.addPath(CGPath(roundedRect: CGRect(origin: CGPoint(x: x, y: y), size: hole), cornerWidth: hole.width * 0.22, cornerHeight: hole.width * 0.22, transform: nil))
                }
            }
            ctx.setFillColor(CGColor(gray: 0.93, alpha: 1)); ctx.fillPath()
            UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
            ctx.saveGState(); ctx.translateBy(x: 0, y: r.height); ctx.scaleBy(x: 1, y: -1)
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: b * 0.2, weight: .bold), .foregroundColor: UIColor(red: 0.96, green: 0.66, blue: 0.24, alpha: 1)]
            for (i, x) in stride(from: r.width * 0.08, to: r.width, by: r.width * 0.31).enumerated() {
                ("\(12 + i / 2)\(i.isMultiple(of: 2) ? "" : "A")  ▸" as NSString).draw(at: CGPoint(x: x, y: b * 0.68), withAttributes: a)
                ("ESTICRAFT 400" as NSString).draw(at: CGPoint(x: x, y: r.height - b * 0.94), withAttributes: a)
            }
            ctx.restoreGState()
        }
    }

    private static func slide(_ image: CIImage, k: CGFloat) -> CIImage {
        let s = min(image.extent.width, image.extent.height), m = (s * 0.17 * k).rounded()
        let frame = CGRect(x: 0, y: 0, width: image.extent.width + m * 2, height: image.extent.height + m * 2)
        let photo = rounded(image, radius: s * 0.022).transformed(by: .init(translationX: m, y: m))
        let base = photo.composited(over: CIImage(color: RGB("#EFEBE2").ci).cropped(to: frame))
        return draw(over: base) { ctx, r in
            let e = r.width * m / frame.width, window = r.insetBy(dx: e, dy: e)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.28)); ctx.setLineWidth(e * 0.03)
            ctx.addPath(CGPath(roundedRect: window, cornerWidth: e * 0.13, cornerHeight: e * 0.13, transform: nil)); ctx.strokePath()
            UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
            ctx.saveGState(); ctx.translateBy(x: 0, y: r.height); ctx.scaleBy(x: 1, y: -1)
            let red = UIColor(red: 0.80, green: 0.22, blue: 0.14, alpha: 1)
            ("EstiCraft" as NSString).draw(at: CGPoint(x: e, y: e * 0.32), withAttributes: [.font: UIFont.systemFont(ofSize: e * 0.3, weight: .heavy, width: .expanded), .foregroundColor: red])
            let small: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: e * 0.18, weight: .medium), .foregroundColor: UIColor(white: 0.25, alpha: 1)]
            ("COLOUR SLIDE" as NSString).draw(at: CGPoint(x: e, y: r.height - e * 0.62), withAttributes: small)
            ctx.restoreGState()
        }
    }
}

/// Repeatable random numbers for artwork that has to look the same every time it is drawn.
nonisolated struct Seeded: RandomNumberGenerator, Sendable {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
