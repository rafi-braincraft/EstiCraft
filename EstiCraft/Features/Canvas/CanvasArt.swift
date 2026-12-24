import CoreImage
import SwiftUI

/// The one drawing of a collage. The editor, the previews and the saved pictures all use it.
struct CanvasArt: View {
    let document: CanvasDocument
    /// Size of one slide in points.
    let slide: CGSize
    /// Draws only this slide. Nil draws them all side by side.
    var page: Int?
    var pictures: [UUID: UIImage] = [:]
    /// Pixels per point, for captions.
    var scale = 2.0
    /// Shows a plus in empty photo slots.
    var editing = false

    var body: some View {
        let first = Double(page ?? 0), count = page == nil ? document.slides : 1
        ZStack(alignment: .topLeading) {
            // Every pattern repeats exactly once per slide, so slides drawn alone still join up.
            CanvasBackdrop(fill: document.fill, unit: slide.width)
            ForEach(page.map(document.elements(on:)) ?? document.elements) { e in
                CanvasPiece(element: e, slide: slide, picture: pictures[e.id], scale: scale, editing: editing)
                    .frame(width: e.w * slide.width, height: e.h * slide.height).rotationEffect(.degrees(e.rotation))
                    .position(x: (e.midX - first) * slide.width, y: e.midY * slide.height)
            }
        }
        .frame(width: slide.width * CGFloat(count), height: slide.height).clipped()
    }
}

struct CanvasBackdrop: View {
    static let patterns = ["Plain", "Paper", "Grid", "Dots", "Check", "Stripes", "Lines"]
    let fill: CanvasFill
    let unit: CGFloat

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: fill.color)))
            let second = Color(hex: fill.color2 ?? (RGB(fill.color).luma > 0.5 ? "#000000" : "#FFFFFF")), strength = fill.color2 == nil ? 0.10 : 1.0, step = unit / 14
            switch fill.pattern {
            case "grid":
                for x in stride(from: step, to: size.width, by: step) { ctx.fill(Path(CGRect(x: x, y: 0, width: unit * 0.0018, height: size.height)), with: .color(second.opacity(strength))) }
                for y in stride(from: step, to: size.height, by: step) { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: unit * 0.0018)), with: .color(second.opacity(strength))) }
            case "lines":
                for y in stride(from: step * 1.4, to: size.height, by: step * 0.8) { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: unit * 0.0018)), with: .color(second.opacity(strength))) }
            case "dots":
                for x in stride(from: step / 2, to: size.width, by: step) { for y in stride(from: step / 2, to: size.height, by: step) { ctx.fill(Path(ellipseIn: CGRect(x: x - unit * 0.006, y: y - unit * 0.006, width: unit * 0.012, height: unit * 0.012)), with: .color(second.opacity(strength))) } }
            case "check":
                let s = unit / 8
                for i in 0..<Int(ceil(size.width / s)) { for j in 0..<Int(ceil(size.height / s)) where (i + j).isMultiple(of: 2) { ctx.fill(Path(CGRect(x: CGFloat(i) * s, y: CGFloat(j) * s, width: s + 0.5, height: s + 0.5)), with: .color(second.opacity(fill.color2 == nil ? 0.08 : 1))) } }
            case "stripes":
                for i in 0..<Int(ceil(size.width / step)) where i.isMultiple(of: 2) { ctx.fill(Path(CGRect(x: CGFloat(i) * step, y: 0, width: step, height: size.height)), with: .color(second.opacity(strength))) }
            case "paper":
                var rng = Seeded(4)
                for _ in 0..<Int(size.width / unit * 900) {
                    let p = CGPoint(x: .random(in: 0...size.width, using: &rng), y: .random(in: 0...size.height, using: &rng)), s = unit * .random(in: 0.001...0.004, using: &rng)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: s * 2.2, height: s)), with: .color((Bool.random(using: &rng) ? Color.black : .white).opacity(0.07)))
                }
            default: break
            }
        }
    }
}

struct CanvasPiece: View {
    let element: CanvasElement
    let slide: CGSize
    let picture: UIImage?
    let scale: Double
    let editing: Bool

    var body: some View {
        switch element.kind {
        case .photo: photo
        case .sticker: StickerView(name: element.sticker ?? "loop", color: element.color)
        case .text: if let layer = element.text { caption(layer) }
        }
    }

    @ViewBuilder private func caption(_ layer: TextLayer) -> some View {
        let short = min(slide.width, slide.height)
        if let art = TextRaster.image(layer, short: short * scale, wrap: element.w * slide.width * scale) {
            let pad = layer.size * layer.scale * short * 0.35
            let side: Alignment = layer.align == .left ? .leading : layer.align == .right ? .trailing : .center
            Image(decorative: art, scale: scale).fixedSize().opacity(layer.opacity)
                .offset(x: layer.shadow != nil || layer.align == .center ? 0 : layer.align == .left ? -pad : pad).frame(width: element.w * slide.width, height: element.h * slide.height, alignment: side)
        }
    }

    @ViewBuilder private var photo: some View {
        if element.photo.cutout, let picture {
            Image(uiImage: picture).resizable().scaledToFit().shadow(color: .black.opacity(element.shadow ? 0.28 : 0), radius: slide.width * 0.018, y: slide.width * 0.010)
        } else {
            let edge = element.border * slide.width, lip = element.lip * slide.width, mask = FrameShape(name: element.shape)
            ZStack {
                if edge > 0 { mask.fill(Color(hex: element.color ?? "#FFFFFF")) }
                GeometryReader { geo in
                    if let picture {
                        let k = max(geo.size.width / picture.size.width, geo.size.height / picture.size.height) * element.photo.zoom
                        let w = picture.size.width * k, h = picture.size.height * k
                        Image(uiImage: picture).resizable().interpolation(.high).frame(width: w, height: h)
                            .position(x: geo.size.width / 2 + element.photo.panX * (w - geo.size.width) / 2, y: geo.size.height / 2 + element.photo.panY * (h - geo.size.height) / 2)
                    } else {
                        Rectangle().fill(Color(white: 0.55).opacity(0.45))
                            .overlay { if editing { Image(systemName: element.photo.file == nil ? "plus" : "hourglass").font(.system(size: min(geo.size.width, geo.size.height) * 0.16, weight: .medium)).foregroundStyle(.white) } }
                    }
                }
                .clipShape(edge > 0 ? FrameShape(name: element.shape == "torn" ? "rect" : element.shape) : mask)
                .padding(EdgeInsets(top: edge, leading: edge, bottom: edge + lip, trailing: edge))
            }
            .compositingGroup().shadow(color: .black.opacity(element.shadow ? 0.28 : 0), radius: slide.width * 0.018, y: slide.width * 0.010)
        }
    }
}

struct FrameShape: Shape {
    static let all = [("rect", "Square"), ("round", "Rounded"), ("circle", "Oval"), ("arch", "Arch"), ("pill", "Pill"), ("torn", "Torn")]
    var name: String

    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height)
        switch name {
        case "round": return Path(roundedRect: r, cornerRadius: s * 0.08)
        case "circle": return Path(ellipseIn: r)
        case "pill": return Path(roundedRect: r, cornerRadius: s / 2)
        case "arch":
            return Path { p in
                let c = min(r.width / 2, r.height)
                p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
                p.addArc(center: CGPoint(x: r.midX, y: r.minY + c), radius: r.width / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
            }
        case "torn":
            return Path { p in
                let around = 2 * (r.width + r.height), step = s / 70, inner = r.insetBy(dx: s * 0.02, dy: s * 0.02)
                var d = 0.0, pts: [CGPoint] = []
                func rough() -> CGFloat { defer { d += step }; let t = d / around * 2 * .pi; return s * 0.018 * (0.5 * sin(t * 37 + 1) + 0.3 * sin(t * 83 + 2) + 0.35 * sin(t * 151)) }
                for x in stride(from: inner.minX, to: inner.maxX, by: step) { pts.append(CGPoint(x: x, y: inner.minY + rough())) }
                for y in stride(from: inner.minY, to: inner.maxY, by: step) { pts.append(CGPoint(x: inner.maxX - rough(), y: y)) }
                for x in stride(from: inner.maxX, to: inner.minX, by: -step) { pts.append(CGPoint(x: x, y: inner.maxY - rough())) }
                for y in stride(from: inner.maxY, to: inner.minY, by: -step) { pts.append(CGPoint(x: inner.minX + rough(), y: y)) }
                p.addLines(pts); p.closeSubpath()
            }
        default: return Path(r)
        }
    }
}

// MARK: - Pictures

/// Renders the photos of a collage at the size they are shown, and only when something about them changed.
@Observable final class CanvasPictures {
    private struct Key: Hashable { var file: String; var recipe: EditRecipe; var cutout: Bool; var px: Int }
    private(set) var images: [UUID: UIImage] = [:]
    /// Photos in which no subject could be found to cut out.
    private(set) var plain: Set<UUID> = []
    @ObservationIgnored private var keys: [UUID: Key] = [:]

    /// `width` is the width of one slide in pixels.
    func load(_ doc: CanvasDocument, project: UUID, width: CGFloat) async {
        for e in doc.photoSlots {
            guard let file = e.photo.file else { images[e.id] = nil; keys[e.id] = nil; continue }
            let need = max(e.w * width, e.h * width / doc.ratio) * max(e.photo.zoom, 1) * 1.35
            let key = Key(file: file, recipe: e.photo.recipe, cutout: e.photo.cutout, px: min(Int(ceil(need / 400)) * 400, 6000))
            guard keys[e.id] != key else { continue }
            keys[e.id] = key
            let (image, found) = await Self.draw(PhotoJob(id: project, file: file, recipe: e.photo.recipe, date: .now), px: CGFloat(key.px), cutout: key.cutout)
            guard keys[e.id] == key else { continue }
            if found { plain.remove(e.id) } else { plain.insert(e.id) }
            images[e.id] = image
        }
    }

    @concurrent nonisolated private static func draw(_ job: PhotoJob, px: CGFloat, cutout: Bool) async -> (UIImage?, Bool) {
        guard let image = await job.render(maxPixel: px) else { return (nil, true) }
        if cutout {
            guard let mask = await job.analysis().subject, let cut = Cutout.make(image, mask: Geometry(job.recipe.crop, size: image.extent.size).apply(mask.placed(in: image.extent))) else { return (Renderer.cgImage(image).map { UIImage(cgImage: $0) }, false) }
            return (Renderer.cgImage(cut).map { UIImage(cgImage: $0) }, true)
        }
        return (Renderer.cgImage(image).map { UIImage(cgImage: $0) }, true)
    }

    /// Drawn pictures for every slot, so a template can be shown before any photo is picked.
    @concurrent nonisolated static func samples(_ doc: CanvasDocument, side: CGFloat, offset: Int = 0) async -> [UUID: UIImage] {
        var out: [UUID: UIImage] = [:]
        for (i, e) in doc.photoSlots.enumerated() {
            let ratio = min(max(e.w * doc.ratio / e.h, 0.5), 2), size = ratio > 1 ? CGSize(width: side, height: side / ratio) : CGSize(width: side * ratio, height: side)
            let art = e.photo.cutout ? SampleArt.portrait : SampleArt.at(i + offset), look = e.photo.recipe.look
            let shape = e.photo.cutout ? CGSize(width: side * 0.8, height: side) : CGSize(width: size.width.rounded(), height: size.height.rounded())
            var image = CIImage(cgImage: art.image(shape))
            if look != nil { image = Renderer.render(RenderSource(image: image), e.photo.recipe) }
            if e.photo.cutout, let cut = Cutout.make(image, mask: SampleArt.portraitMask(shape)) { image = cut }
            out[e.id] = Renderer.cgImage(image, colorSpace: Renderer.srgb).map { UIImage(cgImage: $0) }
        }
        return out
    }
}

enum CanvasExport {
    static func picture(_ doc: CanvasDocument, page: Int, width: CGFloat, pictures: [UUID: UIImage]) -> CGImage? {
        let slide = CGSize(width: 360, height: (360 / doc.ratio).rounded()), scale = width / slide.width
        let renderer = ImageRenderer(content: CanvasArt(document: doc, slide: slide, page: page, pictures: pictures, scale: scale))
        renderer.scale = scale; renderer.isOpaque = true
        return renderer.cgImage
    }

    /// One picture per slide, `width` pixels wide. Photos are loaded slide by slide to keep memory flat.
    static func files(_ doc: CanvasDocument, project: UUID, width: CGFloat = 2160, format: PhotoFormat, progress: SaveProgress) async throws -> [URL] {
        var urls: [URL] = []
        for i in 0..<doc.slides {
            var page = doc
            page.elements = doc.elements(on: i)
            let pictures = CanvasPictures()
            await pictures.load(page, project: project, width: width)
            try Task.checkCancellation()
            // A photo that could not be drawn would otherwise be saved as an empty grey box.
            guard page.photoSlots.allSatisfy({ $0.photo.file == nil || pictures.images[$0.id] != nil }), let cg = picture(page, page: i, width: width, pictures: pictures.images) else { throw PhotoFile.Problem.unreadable }
            let url = Files.temporary(format.ext).deletingLastPathComponent().appending(path: "EstiCraft-\(i + 1)-\(UUID().uuidString.prefix(8)).\(format.ext)")
            try PhotoFile.write(CIImage(cgImage: cg), to: url, format: format, date: .now, altered: doc.photoSlots.contains { $0.photo.cutout || $0.photo.recipe.altersContent })
            urls.append(url); progress.value = Double(i + 1) / Double(doc.slides)
            await Task.yield()
        }
        return urls
    }
}
