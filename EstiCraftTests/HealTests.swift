import CoreImage
import Testing
import UIKit
@testable import EstiCraft

struct HealTests {
    /// Draws a dark blot on a picture, brushes over it and expects the picture back.
    @Test(arguments: [(SampleArt.dunes, CGPoint(x: 0.72, y: 0.80)), (.coast, CGPoint(x: 0.22, y: 0.40)), (.portrait, CGPoint(x: 0.40, y: 0.52)), (.still, CGPoint(x: 0.12, y: 0.70))])
    func aBlotDisappears(_ art: SampleArt, _ at: CGPoint) async throws {
        let size = CGSize(width: 900, height: 1200), clean = art.image(size), r = 26.0
        let marked = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { ctx in
            UIImage(cgImage: clean).draw(at: .zero); UIColor(red: 0.25, green: 0.02, blue: 0.05, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: at.x * size.width - r, y: at.y * size.height - r, width: r * 2, height: r * 2))
        }.cgImage!
        let mask = PhotoEditor.mask([HealStroke(points: [CGPoint(x: at.x - 0.01, y: at.y), CGPoint(x: at.x + 0.01, y: at.y)], width: 0.09)], size)
        let start = Date.now
        let result = try #require(Heal.run(photo: CIImage(cgImage: marked), mask: mask), "nothing came back")
        print("heal \(art) took \(Date.now.timeIntervalSince(start))")
        var recipe = EditRecipe()
        recipe.patches = [HealPatch(file: "p", rect: result.rect)]
        let out = try #require(Renderer.cgImage(Renderer.render(RenderSource(image: CIImage(cgImage: marked), patches: ["p": CIImage(cgImage: result.image)]), recipe), colorSpace: Renderer.srgb))
        let box = CGRect(x: at.x * size.width - r, y: at.y * size.height - r, width: r * 2, height: r * 2)
        let before = difference(marked, clean, box), after = difference(out, clean, box)
        #expect(after < before * 0.1, "\(art): \(before) before, \(after) after")
        let far = CGRect(x: 20, y: 20, width: 200, height: 200)
        #expect(difference(out, clean, far) < 1.5, "healing must not touch the rest")
        if let sheets = ProcessInfo.processInfo.environment["SHEETS"] {
            let view = box.insetBy(dx: -150, dy: -150)
            let pair = UIGraphicsImageRenderer(size: CGSize(width: view.width * 2 + 10, height: view.height)).image { _ in
                UIImage(cgImage: marked.cropping(to: view)!).draw(at: .zero); UIImage(cgImage: out.cropping(to: view)!).draw(at: CGPoint(x: view.width + 10, y: 0))
            }
            try pair.pngData()?.write(to: URL(filePath: sheets).appending(path: "heal-\(art).png"))
        }
    }

    private func difference(_ a: CGImage, _ b: CGImage, _ box: CGRect) -> Double {
        func px(_ i: CGImage) -> [UInt8] {
            var d = [UInt8](repeating: 0, count: Int(box.width) * Int(box.height) * 4)
            let c = CIImage(cgImage: i), h = c.extent.height
            Renderer.context.render(c, toBitmap: &d, rowBytes: Int(box.width) * 4, bounds: CGRect(x: box.minX, y: h - box.maxY, width: box.width, height: box.height), format: .RGBA8, colorSpace: Renderer.srgb)
            return d
        }
        return zip(px(a), px(b)).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(Int(box.width) * Int(box.height) * 3)
    }
}
