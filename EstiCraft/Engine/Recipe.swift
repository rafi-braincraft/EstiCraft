import CoreGraphics
import Foundation

/// Everything done to one photo or clip. The source file is never changed: the recipe is stored
/// beside it and replayed for the preview, the thumbnail and the export.
nonisolated struct EditRecipe: Codable, Hashable, Sendable {
    /// Slider positions that differ from the tool's default, keyed by control id.
    var values: [String: Double] = [:]
    /// Chosen option per tool, for example `textures → dust1`.
    var choices: [String: String] = [:]
    var look: LookUse?
    var camera: LookUse?
    var scene: LookUse?
    var crop = CropState()
    var texts: [TextLayer] = []
    var patches: [HealPatch] = []

    var isUntouched: Bool { self == EditRecipe() }

    subscript(id: String) -> Double {
        get { values[id] ?? ContentPack.shared.control(id)?.def ?? 0 }
        set {
            let def = ContentPack.shared.control(id)?.def ?? 0
            values[id] = abs(newValue - def) < 0.0005 ? nil : newValue
        }
    }

    func isActive(_ tool: ToolSpec) -> Bool {
        choices[tool.id] != nil || (tool.options == nil || tool.mixed == true) && tool.controls.contains { values[$0.id] != nil && $0.gate != true }
    }

    mutating func reset(_ tool: ToolSpec) {
        choices[tool.id] = nil
        tool.controls.forEach { values[$0.id] = nil }
    }

    /// What "copy edits" carries over. Crop, text and heal belong to the photo they were made on.
    var transferable: EditRecipe {
        var copy = self
        copy.crop = CropState(); copy.texts = []; copy.patches = []
        return copy
    }

    mutating func paste(_ other: EditRecipe) {
        let own = self
        self = other.transferable
        crop = own.crop; texts = own.texts; patches = own.patches
    }

    /// Video keeps every tool that can run on each frame in real time.
    var forVideo: EditRecipe {
        var copy = self
        for tool in ContentPack.shared.tools where tool.photoOnly == true { copy.reset(tool) }
        copy.scene = nil; copy.patches = []
        copy.texts = texts.map { var t = $0; t.behindSubject = false; return t }
        return copy
    }

    /// Names of the Pro items in use, so the paywall can say exactly what it is asking for.
    func proItems(in pack: ContentPack = .shared) -> [String] {
        var names: [String] = []
        if let look, let l = pack.look(look.id), l.pro == true { names.append(l.title) }
        if let camera, let c = pack.look(camera.id), c.pro == true { names.append(c.title) }
        if let scene, let s = pack.scene(scene.id), s.pro == true { names.append(s.title) }
        for tool in pack.tools where isActive(tool) {
            let option = tool.options?.first { $0.id == choices[tool.id] }
            if tool.pro == true || option?.pro == true { names.append(option.map { "\(tool.title): \($0.title)" } ?? tool.title) }
        }
        if texts.contains(where: { Fonts.style($0.font).pro }) { names.append("Pro font") }
        return names
    }

    mutating func removeProItems(in pack: ContentPack = .shared) {
        if let look, pack.look(look.id)?.pro == true { self.look = nil }
        if let camera, pack.look(camera.id)?.pro == true { self.camera = nil }
        if let scene, pack.scene(scene.id)?.pro == true { self.scene = nil }
        for tool in pack.tools where isActive(tool) {
            if tool.pro == true { reset(tool) } else if tool.options?.first(where: { $0.id == choices[tool.id] })?.pro == true { choices[tool.id] = nil }
        }
        for i in texts.indices where Fonts.style(texts[i].font).pro { texts[i].font = Fonts.all[0].id }
    }
}

/// A look, camera or scene in use, with any part the person has turned up or down.
nonisolated struct LookUse: Codable, Hashable, Sendable {
    var id: String
    var amounts: [String: Double] = [:]
}

nonisolated struct CropState: Codable, Hashable, Sendable {
    /// Unit rectangle, top-left origin, measured in the turned photo.
    var rect = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Clockwise quarter turns.
    var turns = 0
    var flipH = false
    var flipV = false
    /// Degrees clockwise. The photo is enlarged just enough to keep the frame filled.
    var straighten = 0.0

    var isIdentity: Bool { self == CropState() }

    func frameSize(_ source: CGSize) -> CGSize {
        turns.isMultiple(of: 2) ? source : CGSize(width: source.height, height: source.width)
    }

    func outputSize(_ source: CGSize) -> CGSize {
        let f = frameSize(source)
        return CGSize(width: max(1, (f.width * rect.width).rounded()), height: max(1, (f.height * rect.height).rounded()))
    }

    static func cover(_ size: CGSize, degrees: Double) -> CGFloat {
        let a = abs(degrees) * .pi / 180
        return cos(a) + max(size.width / size.height, size.height / size.width) * sin(a)
    }

    /// Moves the crop, or one corner of it. `ratio` is width over height in unit space when the shape is locked.
    static func drag(_ from: CGRect, corner: CGPoint, by d: CGSize, ratio: CGFloat?) -> CGRect {
        guard corner != .zero else {
            return CGRect(x: min(max(from.minX + d.width, 0), 1 - from.width), y: min(max(from.minY + d.height, 0), 1 - from.height), width: from.width, height: from.height)
        }
        let roomX = corner.x < 0 ? from.maxX : 1 - from.minX, roomY = corner.y < 0 ? from.maxY : 1 - from.minY
        var w = min(max(from.width + d.width * corner.x, 0.06), roomX), h = min(max(from.height + d.height * corner.y, 0.06), roomY)
        if let ratio {
            if w / ratio > h { h = w / ratio } else { w = h * ratio }
            let fit = min(1, roomX / w, roomY / h)
            w *= fit; h *= fit
        }
        return CGRect(x: corner.x < 0 ? from.maxX - w : from.minX, y: corner.y < 0 ? from.maxY - h : from.minY, width: w, height: h)
    }

    /// Largest centred unit rectangle with the given width-to-height ratio.
    static func centered(ratio: CGFloat, in frame: CGSize) -> CGRect {
        let r = ratio / (frame.width / frame.height)
        let size = r > 1 ? CGSize(width: 1, height: 1 / r) : CGSize(width: r, height: 1)
        return CGRect(x: (1 - size.width) / 2, y: (1 - size.height) / 2, width: size.width, height: size.height)
    }
}

/// A repaired area, stored as a small picture that sits on top of the source.
nonisolated struct HealPatch: Codable, Hashable, Sendable {
    var file: String
    /// Unit rectangle in the source, top-left origin.
    var rect: CGRect
}

nonisolated struct TextLayer: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Align: String, Codable, CaseIterable, Sendable { case left, center, right }

    var id = UUID()
    var text = "Your text"
    var font = "grotesk"
    /// Type size as a share of the short side.
    var size = 0.09
    var color = "#FFFFFF"
    var align = Align.center
    /// Letter spacing in ems.
    var tracking = 0.0
    /// Extra line spacing in ems.
    var leading = 0.0
    var opacity = 1.0
    var box: String?
    var boxCorner = 0.25
    var outline: String?
    var outlineWidth = 0.3
    var shadow: String?
    var shadowOpacity = 0.6
    var shadowBlur = 0.4
    var shadowDistance = 0.3
    var behindSubject = false
    /// Unit position, top-left origin.
    var center = CGPoint(x: 0.5, y: 0.5)
    var scale = 1.0
    var rotation = 0.0
}

// Projects outlive app versions, so a field missing from an older file falls back to its default.

nonisolated extension KeyedDecodingContainer {
    func fill<T: Decodable>(_ target: inout T, _ key: Key) { if let v = try? decodeIfPresent(T.self, forKey: key) { target = v } }
    func fill<T: Decodable>(_ target: inout T?, _ key: Key) { target = (try? decodeIfPresent(T.self, forKey: key)) ?? target }
}

nonisolated extension EditRecipe {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&values, .values); c.fill(&choices, .choices)
        c.fill(&look, .look); c.fill(&camera, .camera); c.fill(&scene, .scene)
        c.fill(&crop, .crop); c.fill(&texts, .texts); c.fill(&patches, .patches)
    }
}

nonisolated extension TextLayer {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&id, .id); c.fill(&text, .text); c.fill(&font, .font); c.fill(&size, .size); c.fill(&color, .color)
        c.fill(&align, .align); c.fill(&tracking, .tracking); c.fill(&leading, .leading); c.fill(&opacity, .opacity)
        c.fill(&box, .box); c.fill(&boxCorner, .boxCorner); c.fill(&outline, .outline); c.fill(&outlineWidth, .outlineWidth)
        c.fill(&shadow, .shadow); c.fill(&shadowOpacity, .shadowOpacity); c.fill(&shadowBlur, .shadowBlur); c.fill(&shadowDistance, .shadowDistance)
        c.fill(&behindSubject, .behindSubject); c.fill(&center, .center); c.fill(&scale, .scale); c.fill(&rotation, .rotation)
    }
}
