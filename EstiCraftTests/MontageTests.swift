import AVFoundation
import CoreImage
import Testing
import UIKit
@testable import EstiCraft

struct MontageTests {
    let folder = URL.temporaryDirectory.appending(path: "montage-\(UUID().uuidString)")

    /// Red on top, blue below, with a green bar that moves one pixel per frame.
    func film(_ name: String, size: CGSize, frames: Int, transform: CGAffineTransform = .identity) async throws -> Clip {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await VideoFile.write(to: folder.appending(path: name), size: size, frames: frames, transform: transform) { i in
            let e = CGRect(origin: .zero, size: size)
            let top = CIImage(color: .red).cropped(to: CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
            return CIImage(color: .green).cropped(to: CGRect(x: CGFloat(i), y: 0, width: 8, height: size.height)).composited(over: top.composited(over: CIImage(color: .blue).cropped(to: e)))
        }
        return Clip(kind: .video, file: name, length: Double(frames) / 30, natural: Double(frames) / 30)
    }

    func photo(_ name: String, _ art: SampleArt) throws -> Clip {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PhotoFile.write(CIImage(cgImage: art.image(CGSize(width: 600, height: 800))), to: folder.appending(path: name), format: .jpeg, date: nil, altered: false)
        return Clip(kind: .photo, file: name, length: 1)
    }

    func color(_ image: CGImage, _ x: Double, _ y: Double) -> (Int, Int, Int) {
        let i = CIImage(cgImage: image); var px = [UInt8](repeating: 0, count: 4)
        Renderer.context.render(i, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: (x * i.extent.width).rounded(), y: ((1 - y) * i.extent.height).rounded(), width: 1, height: 1), format: .RGBA8, colorSpace: Renderer.srgb)
        return (Int(px[0]), Int(px[1]), Int(px[2]))
    }

    @Test func sequenceExportsWithTheRightLengthSizeAndOrder() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var a = try await film("a.mov", size: CGSize(width: 320, height: 240), frames: 60)
        a.start = 0.5; a.length = 1; a.speed = 2
        // Recorded sideways, as a phone held upright does.
        var b = try await film("b.mov", size: CGSize(width: 320, height: 240), frames: 30, transform: CGAffineTransform(rotationAngle: .pi / 2).concatenating(.init(translationX: 240, y: 0)))
        b.recipe.look = LookUse(id: "graphite")
        var doc = MontageDocument(clips: [a, try photo("p.jpg", .bloom), b])
        doc.texts = [TextLayer(text: "HELLO", size: 0.2)]
        #expect(abs(doc.duration - 2.5) < 0.001)
        let progress = Locked(0.0)
        let url = try await MontageBuilder.export(doc, folder: folder, short: 360, frameRate: 30) { p in progress.withLock { $0 = max($0, p) } }
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try #require(await VideoFile.info(url))
        #expect(info.size == CGSize(width: 360, height: 640)); #expect(abs(info.seconds - 2.5) < 0.1)
        let shots = await VideoFile.frames(url, at: [0.1, 1.0, 2.2], maxSide: 640)
        try #require(shots.count == 3)
        let top = color(shots[0], 0.9, 0.1), low = color(shots[0], 0.9, 0.9)
        #expect(top.0 > 180 && top.2 < 90, "first clip should be red on top, got \(top)"); #expect(low.2 > 180 && low.0 < 90, "and blue below, got \(low)")
        let gray = color(shots[2], 0.1, 0.5)
        #expect(abs(gray.0 - gray.1) < 14 && abs(gray.1 - gray.2) < 14, "third clip has a black and white look, got \(gray)")
        // Turned a quarter clockwise, red moves from the top to the right.
        #expect(color(shots[2], 0.85, 0.2) != color(shots[2], 0.15, 0.2))
        if let out = ProcessInfo.processInfo.environment["SHEETS"] { for (i, s) in shots.enumerated() { try? UIImage(cgImage: s).jpegData(compressionQuality: 0.9)?.write(to: URL(filePath: out).appending(path: "montage-\(i).jpg")) } }
    }

    @Test(arguments: [MontageDocument.Layout.stack, .booth]) func clipsPlayTogether(_ layout: MontageDocument.Layout) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let doc = MontageDocument(layout: layout, clips: [try photo("1.jpg", .dunes), try await film("v.mov", size: CGSize(width: 320, height: 240), frames: 24), try photo("3.jpg", .coast)])
        #expect(abs(doc.duration - 0.8) < 0.001)
        let url = try await MontageBuilder.export(doc, folder: folder, short: 360, frameRate: 30) { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try #require(await VideoFile.info(url))
        #expect(abs(info.seconds - 0.8) < 0.1)
        let shot = try #require(await VideoFile.frames(url, at: [0.4], maxSide: 640).first)
        let middle = color(shot, 0.8, doc.cells[1].minY + doc.cells[1].height * 0.15)
        #expect(middle.0 > 160 && middle.1 < 110, "the video belongs in the middle cell, got \(middle)")
        if let out = ProcessInfo.processInfo.environment["SHEETS"] { try? UIImage(cgImage: shot).jpegData(compressionQuality: 0.9)?.write(to: URL(filePath: out).appending(path: "montage-\(layout.rawValue).jpg")) }
    }

    @Test func splitKeepsEverySecond() {
        var clip = Clip(file: "x.mov", start: 1, length: 4, natural: 9)
        clip.speed = 2
        var doc = MontageDocument(clips: [clip])
        let cut = doc.split(at: 0.5), sliver = doc.split(at: 0.01)
        #expect(cut && !sliver); #expect(doc.clips.count == 2)
        #expect(doc.clips[0].length == 1 && doc.clips[1].start == 2 && doc.clips[1].length == 3)
        #expect(abs(doc.duration - 2) < 0.0001)
    }
}
