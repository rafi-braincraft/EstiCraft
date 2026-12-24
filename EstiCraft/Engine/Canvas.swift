import CoreGraphics
import Foundation

/// A collage, or a carousel when it has more than one slide.
///
/// Positions use slides as the unit: x runs from 0 to `slides`, y from 0 to 1. A photo that starts
/// on one slide and ends on the next simply has a frame that crosses a whole number.
nonisolated struct CanvasDocument: Codable, Hashable, Sendable {
    var title = "Untitled"
    /// Width of one slide divided by its height.
    var ratio = 0.8
    var slides = 1
    var fill = CanvasFill()
    var elements: [CanvasElement] = []

    static let maxSlides = 20

    var photoSlots: [CanvasElement] { elements.filter { $0.kind == .photo } }
    var emptySlots: Int { photoSlots.filter { $0.photo.file == nil }.count }

    /// Everything that shows on one slide, including what reaches over from its neighbours.
    func elements(on slide: Int) -> [CanvasElement] {
        elements.filter { let reach = hypot($0.w, $0.h / ratio) / 2; return $0.midX + reach > Double(slide) && $0.midX - reach < Double(slide + 1) }
    }

    func proItems() -> [String] {
        var names = photoSlots.flatMap { $0.photo.recipe.proItems() }
        if elements.contains(where: { $0.text.map { Fonts.style($0.font).pro } ?? false }) { names.append("Pro font") }
        return names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    mutating func removeProItems() {
        for i in elements.indices {
            elements[i].photo.recipe.removeProItems()
            if let font = elements[i].text?.font, Fonts.style(font).pro { elements[i].text?.font = Fonts.all[0].id }
        }
    }

    /// Puts files into empty photo slots in reading order. Returns the files that did not fit.
    mutating func place(_ files: [String]) -> [String] {
        var left = files[...]
        for i in elements.indices where elements[i].kind == .photo && elements[i].photo.file == nil {
            guard let next = left.popFirst() else { break }
            elements[i].photo.file = next
        }
        return Array(left)
    }

    mutating func addSlide() {
        guard slides < Self.maxSlides else { return }
        slides += 1
    }

    /// Removes a slide with everything centred on it and closes the gap.
    mutating func removeSlide(_ index: Int) {
        guard slides > 1, (0..<slides).contains(index) else { return }
        let from = Double(index)
        elements.removeAll { (from..<from + 1).contains($0.midX) }
        for i in elements.indices where elements[i].midX >= from + 1 { elements[i].x -= 1 }
        slides -= 1
    }

    mutating func moveSlide(_ from: Int, to: Int) {
        guard from != to, (0..<slides).contains(from), (0..<slides).contains(to) else { return }
        var order = Array(0..<slides)
        order.insert(order.remove(at: from), at: to)
        for i in elements.indices {
            let slide = min(max(Int(elements[i].midX.rounded(.down)), 0), slides - 1)
            elements[i].x += Double(order.firstIndex(of: slide)! - slide)
        }
    }
}

nonisolated struct CanvasFill: Codable, Hashable, Sendable {
    var color = "#F3F3F1"
    var color2: String?
    /// paper, grid, dots, check, stripes or lines
    var pattern: String?
}

nonisolated struct CanvasElement: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable { case photo, text, sticker }

    var id = UUID()
    var kind = Kind.photo
    var x = 0.1, y = 0.1, w = 0.8, h = 0.8
    var rotation = 0.0
    var photo = PhotoFill()
    /// rect, round, circle, arch, pill or torn
    var shape = "rect"
    /// Width of the frame as a share of the slide width, with an optional deeper bottom edge.
    var border = 0.0
    var lip = 0.0
    var color: String?
    var shadow = false
    var text: TextLayer?
    var sticker: String?

    var midX: Double { x + w / 2 }
    var midY: Double { y + h / 2 }
}

nonisolated struct PhotoFill: Codable, Hashable, Sendable {
    var file: String?
    var zoom = 1.0
    /// Pan as a share of the hidden margin, −1 to 1.
    var panX = 0.0, panY = 0.0
    var recipe = EditRecipe()
    /// Lifts the subject off its background and gives it a sticker outline.
    var cutout = false
}

// MARK: - Templates

nonisolated struct TemplateSpec: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var group: String
    var pro: Bool?
    var trend: Bool?
    var ratio: Double
    var slides: Int?
    var bg: String
    var bg2: String?
    var pattern: String?
    var look: String?
    var items: [ItemSpec]?
    var video: VideoSpec?

    var isCarousel: Bool { (slides ?? 1) > 1 }
    var mediaCount: Int { video?.clips ?? (items ?? []).filter { $0.t == "photo" }.count }
    var usesCutout: Bool { (items ?? []).contains { $0.cutout == true } }

    /// An empty video in this template's shape.
    func montage() -> MontageDocument {
        MontageDocument(title: title, layout: video.flatMap { MontageDocument.Layout(rawValue: $0.layout) } ?? .sequence, ratio: ratio, background: bg)
    }

    /// What the card shows. A video is drawn as the frames it is made of.
    var preview: CanvasDocument {
        guard let video else { return document() }
        var m = montage()
        m.clips = (0..<video.clips).map { _ in Clip() }
        return CanvasDocument(title: title, ratio: ratio, fill: CanvasFill(color: bg), elements: m.cells.map { c in
            var e = CanvasElement(x: c.minX, y: c.minY, w: c.width, h: c.height)
            if let look { e.photo.recipe.look = LookUse(id: look) }
            return e
        })
    }

    func document() -> CanvasDocument {
        CanvasDocument(title: title, ratio: ratio, slides: slides ?? 1, fill: CanvasFill(color: bg, color2: bg2, pattern: pattern),
                       elements: (items ?? []).map { $0.element(look: look) })
    }
}

nonisolated struct VideoSpec: Codable, Hashable, Sendable {
    /// sequence, stack or booth
    var layout: String
    var clips: Int
    var seconds: Double?
}

/// One line of a template file.
nonisolated struct ItemSpec: Codable, Hashable, Sendable {
    /// photo, text or sticker
    var t: String
    var x: Double, y: Double, w: Double, h: Double
    var r: Double?
    var shape: String?
    var border: Double?
    var lip: Double?
    var color: String?
    var shadow: Bool?
    var cutout: Bool?
    var s: String?
    var font: String?
    var size: Double?
    var align: String?
    var tracking: Double?
    var leading: Double?
    var box: String?

    func element(look: String?) -> CanvasElement {
        var e = CanvasElement(kind: CanvasElement.Kind(rawValue: t) ?? .photo, x: x, y: y, w: w, h: h, rotation: r ?? 0)
        e.shape = shape ?? "rect"; e.border = border ?? 0; e.lip = lip ?? 0; e.color = color; e.shadow = shadow ?? false
        e.photo.cutout = cutout ?? false
        if let look, e.kind == .photo { e.photo.recipe.look = LookUse(id: look) }
        if e.kind == .sticker { e.sticker = s }
        if e.kind == .text {
            e.text = TextLayer(text: s ?? "", font: font ?? "grotesk", size: size ?? 0.07, color: color ?? "#1A1A1A",
                               align: .init(rawValue: align ?? "center") ?? .center, tracking: tracking ?? 0, leading: leading ?? 0, box: box)
        }
        return e
    }
}

nonisolated extension CanvasDocument {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&title, .title); c.fill(&ratio, .ratio); c.fill(&slides, .slides); c.fill(&fill, .fill); c.fill(&elements, .elements)
    }
}

nonisolated extension CanvasElement {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&id, .id); c.fill(&kind, .kind); c.fill(&x, .x); c.fill(&y, .y); c.fill(&w, .w); c.fill(&h, .h); c.fill(&rotation, .rotation)
        c.fill(&photo, .photo); c.fill(&shape, .shape); c.fill(&border, .border); c.fill(&lip, .lip); c.fill(&color, .color)
        c.fill(&shadow, .shadow); c.fill(&text, .text); c.fill(&sticker, .sticker)
    }
}

nonisolated extension PhotoFill {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&file, .file); c.fill(&zoom, .zoom); c.fill(&panX, .panX); c.fill(&panY, .panY); c.fill(&recipe, .recipe); c.fill(&cutout, .cutout)
    }
}
