import CoreImage
import SwiftUI

enum EditSection: String, CaseIterable, Identifiable {
    case looks, cameras, light, effects, adjust, retouch, text, crop, heal
    var id: String { rawValue }
    var title: String { self == .light ? "Relight" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var icon: String {
        switch self {
        case .looks: "camera.filters"
        case .cameras: "camera"
        case .light: "sun.horizon"
        case .effects: "sparkles"
        case .adjust: "slider.horizontal.3"
        case .retouch: "face.smiling"
        case .text: "textformat"
        case .crop: "crop.rotate"
        case .heal: "bandage"
        }
    }
    static let video: [EditSection] = [.looks, .cameras, .effects, .adjust]
}

/// Undo and redo for any document.
struct History<Value: Equatable> {
    private(set) var past: [Value] = []
    private(set) var future: [Value] = []

    /// Remembers a state. Call it before a change, once per gesture.
    mutating func mark(_ value: Value) {
        if past.last != value { past.append(value); if past.count > 80 { past.removeFirst() } }
        future = []
    }

    mutating func undo(_ value: inout Value) { while let last = past.popLast() { if last != value { future.append(value); value = last; return } } }
    mutating func redo(_ value: inout Value) { while let next = future.popLast() { if next != value { past.append(value); value = next; return } } }
}

/// One recipe being edited, with its history. Photos, clips and photos inside a collage share it.
@Observable final class EditSession {
    var recipe: EditRecipe
    let sections: [EditSection]
    var section: EditSection
    var tool: ToolSpec?
    var textID: UUID?
    var comparing = false
    /// Shape the crop is locked to: nil is free, 0 is the photo's own.
    var cropShape: CGFloat?
    /// Preview-size picture that edits are shown on.
    var source: RenderSource? { didSet { small = source.map(Self.shrink); thumbs = [:]; thumbVersion += 1 } }
    private(set) var thumbVersion = 0
    private(set) var searching = true
    var history = History<EditRecipe>()
    /// Set when a larger document keeps the history instead.
    @ObservationIgnored var marked: (() -> Void)?
    @ObservationIgnored private var small: RenderSource?
    @ObservationIgnored private var thumbs: [String: UIImage] = [:]

    init(_ recipe: EditRecipe = EditRecipe(), sections: [EditSection] = EditSection.allCases) {
        self.recipe = recipe; self.sections = sections; section = sections[0]
    }

    var isVideo: Bool { source?.isVideo ?? (sections == [.text]) }
    var hasFace: Bool { !(source?.analysis.faces.isEmpty ?? true) }
    var hasSubject: Bool { source?.analysis.subject != nil }

    // MARK: History

    func checkpoint() { if let marked { marked() } else { history.mark(recipe) } }
    /// Works on a copy, so an edit may read the session while it runs.
    func change(_ edit: (inout EditRecipe) -> Void) { checkpoint(); var new = recipe; edit(&new); recipe = new }
    func undo() { history.undo(&recipe); settle() }
    func redo() { history.redo(&recipe); settle() }

    private func settle() { if let textID, !recipe.texts.contains(where: { $0.id == textID }) { self.textID = nil } }

    // MARK: Values

    func value(_ id: String) -> Binding<Double> {
        Binding { self.recipe[id] } set: { self.recipe[id] = $0 }
    }

    var text: TextLayer? {
        get { recipe.texts.first { $0.id == textID } }
        set { if let newValue, let i = recipe.texts.firstIndex(where: { $0.id == newValue.id }) { recipe.texts[i] = newValue } }
    }

    // MARK: Pictures

    func setAnalysis(_ analysis: Analysis) { source?.analysis = analysis; searching = false }

    /// What to draw right now. Cropping and healing show the whole photo so that nothing is hidden.
    var picture: CIImage? {
        guard let source else { return nil }
        var r = recipe
        if comparing { r = EditRecipe(); r.crop = recipe.crop }
        switch section {
        case .crop where !comparing: r.crop.rect = CGRect(x: 0, y: 0, width: 1, height: 1); r.choices["borders"] = nil; r.camera?.amounts["frame"] = 0
        case .heal: r = Self.flat(r)
        default: break
        }
        return Renderer.render(source, r)
    }

    /// The recipe without anything that would move pixels, so a brush lands where the finger is.
    static func flat(_ recipe: EditRecipe) -> EditRecipe {
        var r = recipe
        r.crop = CropState(); r.texts = []; r.choices["borders"] = nil; r.choices["date"] = nil
        r.camera?.amounts["frame"] = 0; r.camera?.amounts["date"] = 0
        for id in ["eyes.size", "eyes.distance", "nose.size", "nose.lift", "lips.height", "lips.width", "face.chin", "face.cheeks", "face.angle"] { r.values[id] = nil }
        return r
    }

    func thumb(_ key: String, _ recipe: EditRecipe) async -> UIImage? {
        if let hit = thumbs[key] { return hit }
        guard let small else { return nil }
        let version = thumbVersion, image = await Self.draw(small, recipe)
        if version == thumbVersion { thumbs[key] = image }
        return image
    }

    nonisolated private static func shrink(_ source: RenderSource) -> RenderSource {
        var s = source
        let k = min(1, 260 / max(source.image.extent.width, source.image.extent.height))
        guard let cg = Renderer.cgImage(source.image.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true)) else { return s }
        s.image = CIImage(cgImage: cg)
        return s
    }

    @concurrent nonisolated static func draw(_ source: RenderSource, _ recipe: EditRecipe) async -> UIImage? {
        Renderer.cgImage(Renderer.render(source, recipe), colorSpace: Renderer.srgb).map { UIImage(cgImage: $0) }
    }
}
