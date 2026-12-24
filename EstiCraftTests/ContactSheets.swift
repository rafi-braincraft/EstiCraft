import CoreImage
import Testing
import UIKit
@testable import EstiCraft

/// Renders every look and tool onto labelled sheets for checking by eye.
///
/// Skipped unless a folder is given:
/// `TEST_RUNNER_SHEETS=/tmp/sheets xcodebuild test -only-testing:EstiCraftTests/ContactSheets …`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SHEETS"] != nil), .serialized)
struct ContactSheets {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["SHEETS"] ?? NSTemporaryDirectory())
    let pack = ContentPack.shared

    static func source(_ art: SampleArt, _ size: CGSize = CGSize(width: 600, height: 750)) -> RenderSource {
        var s = RenderSource(image: CIImage(cgImage: art.image(size)))
        s.date = Date(timeIntervalSince1970: 1_719_400_000)
        if art == .portrait { s.analysis = Analysis(faces: [.sample(size)], subject: SampleArt.portraitMask(size), average: RGB("#8A8078")) }
        return s
    }

    func sheet(_ name: String, columns: Int, cell: CGFloat, _ items: [(String, RenderSource, EditRecipe)]) throws {
        let height = cell * 1.25 + 22, rows = (items.count + columns - 1) / columns
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: cell * CGFloat(columns), height: height * CGFloat(rows)), format: format).image { ctx in
            UIColor(white: 0.93, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 9999, height: 9999))
            for (i, item) in items.enumerated() {
                let out = Renderer.render(item.1, item.2), at = CGPoint(x: CGFloat(i % columns) * cell, y: CGFloat(i / columns) * height)
                guard let cg = Renderer.cgImage(out) else { Issue.record("\(item.0) did not render"); continue }
                let k = min((cell - 6) / CGFloat(cg.width), cell * 1.25 / CGFloat(cg.height))
                UIImage(cgImage: cg).draw(in: CGRect(x: at.x + 3, y: at.y + 2, width: CGFloat(cg.width) * k, height: CGFloat(cg.height) * k))
                (item.0 as NSString).draw(at: CGPoint(x: at.x + 5, y: at.y + cell * 1.25 + 4), withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .medium)])
            }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try image.jpegData(compressionQuality: 0.88)!.write(to: folder.appending(path: "\(name).jpg"))
    }

    func recipe(_ edit: (inout EditRecipe) -> Void) -> EditRecipe { var r = EditRecipe(); edit(&r); return r }

    @Test func art() throws {
        try sheet("art", columns: 3, cell: 480, SampleArt.allCases.map { ($0.rawValue, Self.source($0), EditRecipe()) })
    }

    @Test func looks() throws {
        for art in [SampleArt.still, .portrait, .coast] {
            try sheet("looks-\(art.rawValue)", columns: 8, cell: 220, [("Original", Self.source(art), EditRecipe())] + pack.looks.map { l in (l.title, Self.source(art), recipe { $0.look = LookUse(id: l.id) }) })
        }
    }

    @Test func cameras() throws {
        for art in [SampleArt.city, .portrait] {
            try sheet("cameras-\(art.rawValue)", columns: 5, cell: 340, [("Original", Self.source(art), EditRecipe())] + pack.cameras.map { l in (l.title, Self.source(art), recipe { $0.camera = LookUse(id: l.id) }) })
        }
    }

    @Test func scenes() throws {
        try sheet("scenes", columns: 4, cell: 400, [("Original", Self.source(.portrait), EditRecipe())] + pack.scenes.map { s in (s.title, Self.source(.portrait), recipe { $0.scene = LookUse(id: s.id) }) })
    }

    @Test func adjust() throws {
        var items: [(String, RenderSource, EditRecipe)] = [("Original", Self.source(.coast), EditRecipe())]
        for c in pack.groups.first(where: { $0.id == "adjust" })!.tools.flatMap(\.controls) {
            for v in c.min < 0 ? [-0.7, 0.7] : [0.8] { items.append(("\(c.title) \(v)", Self.source(.coast), recipe { $0[c.id] = v })) }
        }
        try sheet("adjust", columns: 7, cell: 240, items)
    }

    @Test func effects() throws {
        var items: [(String, RenderSource, EditRecipe)] = [("Original", Self.source(.city), EditRecipe())]
        for t in pack.groups.first(where: { $0.id == "effects" })!.tools where t.photoOnly != true && !["textures", "borders", "date"].contains(t.id) {
            if let options = t.options { for o in options { items.append(("\(t.title) \(o.title)", Self.source(.city), recipe { $0.choices[t.id] = o.id })) } }
            else { items.append((t.title, Self.source(.city), recipe { r in t.controls.filter { $0.gate != true }.forEach { r[$0.id] = 0.7 } })) }
        }
        try sheet("effects", columns: 6, cell: 300, items)
        let textures = pack.tool("textures")!.options!
        try sheet("textures", columns: 6, cell: 300, textures.map { o in (o.title, Self.source(.still), recipe { $0.choices["textures"] = o.id }) })
        let frames = pack.tool("borders")!.options!.map { o in (o.title, Self.source(.dunes), recipe { $0.choices["borders"] = o.id }) }
        try sheet("borders", columns: 5, cell: 320, frames + pack.tool("date")!.options!.map { o in ("Date \(o.title)", Self.source(.dunes), recipe { $0.choices["date"] = o.id }) })
    }

    @Test func retouch() throws {
        let size = CGSize(width: 800, height: 1000)
        var items: [(String, RenderSource, EditRecipe)] = [("Original", Self.source(.portrait, size), EditRecipe())]
        for t in pack.tools where t.photoOnly == true {
            for c in t.controls where c.gate != true { for v in c.min < 0 ? [-1.0, 1] : [1.0] { items.append(("\(t.title) \(c.title) \(v)", Self.source(.portrait, size), recipe { $0[c.id] = v })) } }
            for o in t.options ?? [] { items.append(("\(t.title) \(o.title)", Self.source(.portrait, size), recipe { $0.choices[t.id] = o.id })) }
        }
        try sheet("retouch", columns: 8, cell: 270, items)
    }
}

extension FaceMap {
    /// Landmarks of the painted portrait, in the layout Vision uses.
    static func sample(_ size: CGSize) -> FaceMap {
        let u = min(size.width, size.height * 0.8), c = CGPoint(x: size.width / 2, y: size.height * 0.44)
        func at(_ p: [(Double, Double)]) -> [CGPoint] { p.map { CGPoint(x: (c.x + $0.0 * u) / size.width, y: 1 - (c.y + $0.1 * u) / size.height) } }
        func eye(_ s: Double) -> [(Double, Double)] { [(s * 0.036, -0.018), (s * 0.062, -0.040), (s * 0.095, -0.042), (s * 0.130, -0.020), (s * 0.100, -0.005), (s * 0.062, -0.004)] }
        func brow(_ s: Double) -> [(Double, Double)] { [(s * 0.036, -0.085), (s * 0.075, -0.102), (s * 0.115, -0.098), (s * 0.148, -0.076)] }
        return FaceMap(
            contour: at([(-0.203, -0.06), (-0.20, 0.03), (-0.18, 0.12), (-0.14, 0.205), (-0.075, 0.268), (0, 0.29), (0.075, 0.268), (0.14, 0.205), (0.18, 0.12), (0.20, 0.03), (0.203, -0.06)]),
            leftEye: at(eye(-1)), rightEye: at(eye(1)), leftBrow: at(brow(-1)), rightBrow: at(brow(1)),
            nose: at([(-0.012, -0.02), (0.012, -0.02), (0.036, 0.10), (0, 0.115), (-0.036, 0.10)]),
            outerLips: at([(-0.070, 0.170), (-0.026, 0.153), (0, 0.158), (0.026, 0.153), (0.070, 0.170), (0.040, 0.197), (0, 0.206), (-0.040, 0.197)]),
            innerLips: at([(-0.05, 0.172), (0, 0.170), (0.05, 0.172), (0, 0.180)]),
            leftPupil: at([(-0.083, -0.022)])[0], rightPupil: at([(0.083, -0.022)])[0])
    }
}
