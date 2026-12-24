import CoreImage
import Testing
import UIKit
@testable import EstiCraft

struct EngineTests {
    let pack = ContentPack.shared
    static let size = CGSize(width: 320, height: 400)
    static let photo = ContactSheets.source(.portrait, size)

    /// Eight-bit pixels, top row first.
    static func pixels(_ image: CIImage) -> [UInt8] {
        let e = image.extent, w = Int(e.width), h = Int(e.height)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        Renderer.context.render(image, toBitmap: &out, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: Renderer.srgb)
        return out
    }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> (mean: Double, worst: Int) {
        guard a.count == b.count else { return (255, 255) }
        var sum = 0, worst = 0
        for i in a.indices { let d = abs(Int(a[i]) - Int(b[i])); sum += d; worst = max(worst, d) }
        return (Double(sum) / Double(a.count), worst)
    }

    static func recipe(_ edit: (inout EditRecipe) -> Void) -> EditRecipe { var r = EditRecipe(); edit(&r); return r }

    /// Every slider and option in the catalogue, turned on one at a time.
    static var everything: [(String, EditRecipe)] {
        let pack = ContentPack.shared
        var all: [(String, EditRecipe)] = []
        for tool in pack.tools {
            for c in tool.controls where c.gate != true { for v in c.min < 0 ? [-0.8, 0.8] : [0.8] { all.append(("\(c.id) \(v)", recipe { $0[c.id] = v })) } }
            for o in tool.options ?? [] { all.append(("\(tool.id) \(o.id)", recipe { $0.choices[tool.id] = o.id })) }
        }
        all += (pack.looks).map { l in ("look \(l.id)", recipe { $0.look = LookUse(id: l.id) }) }
        all += (pack.cameras).map { l in ("camera \(l.id)", recipe { $0.camera = LookUse(id: l.id) }) }
        all += (pack.scenes).map { l in ("scene \(l.id)", recipe { $0.scene = LookUse(id: l.id) }) }
        return all
    }

    @Test func untouchedRecipeKeepsThePhoto() {
        let out = Renderer.render(Self.photo, EditRecipe())
        #expect(out.extent == Self.photo.image.extent)
        #expect(Self.difference(Self.pixels(Self.photo.image), Self.pixels(out)).worst <= 1)
    }

    @Test func everythingInTheCatalogueDoesSomething() {
        let before = Self.pixels(Self.photo.image)
        // The painted face has a closed mouth, no dust, and nothing bright enough for a star.
        let quiet: Set = ["teeth.amount 0.8", "specks.threshold 0.8", "stars cross", "stars diagonal", "stars six", "stars eight", "stars streak"]
        for (name, recipe) in Self.everything {
            let out = Renderer.render(Self.photo, recipe), after = Self.pixels(out)
            #expect(!out.extent.isInfinite && !out.extent.isEmpty, "\(name) has no size")
            #expect(stride(from: 0, to: after.count, by: 4).contains { after[$0] > 24 }, "\(name) came out black")
            if !quiet.contains(name) { #expect(Self.difference(before, after).worst > 3, "\(name) changed nothing") }
        }
    }

    /// Core Image smears the photo when a kernel is given a smaller extent than its input.
    @Test func faceToolsLeaveTheRestOfThePhotoAlone() {
        let before = Self.pixels(Self.photo.image), w = Int(Self.size.width), h = Int(Self.size.height)
        let roi = Self.photo.analysis.regions(for: Self.size)[0].roi
        for tool in pack.groups.first(where: { $0.id == "retouch" })!.tools where tool.id != "tan" {
            for c in tool.controls where c.gate != true {
                let after = Self.pixels(Renderer.render(Self.photo, Self.recipe { $0[c.id] = 1 }))
                var worst = 0
                for y in 0..<h { for x in 0..<w where !roi.contains(CGPoint(x: x, y: h - 1 - y)) { for k in 0..<3 { worst = max(worst, abs(Int(before[(y * w + x) * 4 + k]) - Int(after[(y * w + x) * 4 + k]))) } } }
                #expect(worst <= 1, "\(c.id) touched pixels outside the face")
            }
        }
    }

    /// Glow adds a wide blur of the photo to itself. The numbers were measured on a finished example of the
    /// wanted glow: a colour chart whose black squares show the added light and nothing else.
    @Test func glowMatchesTheExample() {
        let side = 554.0, cell = side / 10
        let colors: [Int: [Int]] = [-8: [243, 0, 168], -6: [187, 0, 255], -4: [71, 0, 250], -2: [1, 255, 7], 0: [254, 255, 65], 2: [255, 108, 0], 4: [247, 0, 11], 6: [243, 0, 168], 8: [187, 0, 255]]
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let chart = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
            for row in 0..<10 { for column in 0..<10 {
                let v = (colors[column - row] ?? [0, 0, 0]).map { CGFloat($0) / 255 }
                UIColor(red: v[0], green: v[1], blue: v[2], alpha: 1).setFill()
                c.fill(CGRect(x: Double(column) * cell, y: Double(row) * cell, width: cell, height: cell))
            } }
        }
        let source = RenderSource(image: CIImage(cgImage: chart.cgImage!))
        // Row, column, then the colour at 50 and at 100.
        let wanted: [(Int, Int, [Int], [Int])] = [
            (0, 1, [44, 35, 8], [87, 69, 15]), (0, 2, [255, 146, 3], [255, 184, 3]), (0, 9, [23, 0, 30], [45, 0, 61]),
            (1, 2, [52, 37, 8], [103, 73, 16]), (1, 7, [255, 1, 219], [255, 1, 255]), (5, 1, [94, 3, 255], [114, 6, 255]),
            (5, 2, [8, 26, 27], [15, 52, 52]), (5, 4, [27, 51, 8], [53, 102, 15]), (5, 5, [255, 255, 85], [255, 255, 104]),
        ]
        for (amount, half) in [(0.5, true), (1.0, false)] {
            let out = Self.pixels(Renderer.render(source, Self.recipe { $0["glow.amount"] = amount }))
            for (row, column, at50, at100) in wanted {
                let i = (Int((Double(row) + 0.5) * cell) * Int(side) + Int((Double(column) + 0.5) * cell)) * 4
                let got = (0..<3).map { Int(out[i + $0]) }, want = half ? at50 : at100
                #expect(zip(got, want).allSatisfy { abs($0 - $1) <= 5 }, "glow \(amount), row \(row), column \(column): \(got) instead of \(want)")
            }
        }
    }

    /// The preview must match the saved file, or people would tune one thing and get another.
    @Test func previewMatchesFullSize() {
        let big = ContactSheets.source(.portrait, CGSize(width: 960, height: 1200))
        var small = big
        small.image = big.image.transformed(by: .init(scaleX: 1 / 3, y: 1 / 3), highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: Self.size))
        // Grain and hairline scratches are finer than a small preview can show.
        let fine: Set = ["grain.amount 0.8", "sharpen 0.8", "scene filmflash"]
        for (name, recipe) in Self.everything where !fine.contains(name) && !name.hasPrefix("textures") && !name.hasPrefix("borders") && !name.hasPrefix("camera") {
            let a = Renderer.render(small, recipe), b = Renderer.render(big, recipe).transformed(by: .init(scaleX: 1 / 3, y: 1 / 3), highQualityDownsample: true).cropped(to: a.extent)
            #expect(Self.difference(Self.pixels(a), Self.pixels(b)).mean < 4, "\(name) looks different at full size")
        }
    }

    /// Photos above nine megapixels draw their wide blurs from a small copy made up front.
    @Test func largePhotosMatchThePreviewToo() {
        let big = ContactSheets.source(.portrait, CGSize(width: 2880, height: 3600)), k = 1.0 / 9
        var small = big
        small.image = big.image.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: Self.size))
        var recipes = ["golden", "pinkdusk", "seamless", "window"].map { id in ("scene \(id)", Self.recipe { $0.scene = LookUse(id: id) }) }
        for id in ["glow", "mist", "halation", "dehaze", "clarity", "brilliance", "highlights", "shadows", "prism", "smooth", "tan", "studio", "refocus"] {
            guard let tool = pack.tool(id) else { Issue.record("no tool \(id)"); continue }
            recipes.append((id, Self.recipe { r in for c in tool.controls { r[c.id] = 0.7 }; r.choices[id] = tool.options?.first?.id }))
        }
        for kind in pack.tool("blur")?.options ?? [] { recipes.append(("blur \(kind.id)", Self.recipe { $0["blur.amount"] = 0.7; $0.choices["blur"] = kind.id })) }
        for (name, recipe) in recipes {
            let a = Renderer.render(small, recipe), b = Renderer.render(big, recipe).transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true).cropped(to: a.extent)
            #expect(Self.difference(Self.pixels(a), Self.pixels(b)).mean < 4, "\(name) looks different on a large photo")
        }
    }
}
