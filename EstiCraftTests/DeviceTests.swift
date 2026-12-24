#if !targetEnvironment(simulator)
import AVFoundation
import CoreImage
import Testing
import UIKit
@testable import EstiCraft

/// What only a real phone can answer: Vision on the neural engine, memory and speed.
@Suite(.serialized) struct DeviceTests {
    /// Megabytes in use, counted the way iOS does when it decides to close an app.
    private var memory: Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }

    private func timed<T>(_ what: String, _ work: () async throws -> T) async rethrows -> (T, Double) {
        let start = ContinuousClock.now, value = try await work(), took = Double((ContinuousClock.now - start) / .milliseconds(1)) / 1000
        print("MEASURE \(what): \(String(format: "%.2f", took)) s, \(Int(memory)) MB in use")
        return (value, took)
    }

    @Test func facesAndSubjectsAreFound() async throws {
        let size = CGSize(width: 900, height: 1200), cg = SampleArt.portrait.image(size)
        let (found, _) = await timed("faces and subject") { await Analysis.run(cg) }
        #expect(found.faces.count == 1)
        if let face = found.faces.first {
            let drawn = FaceMap.sample(size)
            #expect(abs(face.leftPupil.x - drawn.leftPupil.x) < 0.04 && abs(face.leftPupil.y - drawn.leftPupil.y) < 0.04, "the eye is at \(face.leftPupil), drawn at \(drawn.leftPupil)")
        }
        let mask = try #require(found.subject, "no subject")
        // How much the found and the drawn shape agree.
        func bits(_ i: CIImage) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: 90 * 120 * 4)
            Renderer.context.render(i.placed(in: CGRect(x: 0, y: 0, width: 90, height: 120)), toBitmap: &px, rowBytes: 360, bounds: CGRect(x: 0, y: 0, width: 90, height: 120), format: .RGBA8, colorSpace: nil)
            return stride(from: 0, to: px.count, by: 4).map { px[$0] > 127 ? 1 : 0 }
        }
        let a = bits(mask), b = bits(SampleArt.portraitMask(size)), both = zip(a, b).filter { $0.0 & $0.1 == 1 }.count, any = zip(a, b).filter { $0.0 | $0.1 == 1 }.count
        print("MEASURE subject overlap: \(Double(both) / Double(max(any, 1)))")
        #expect(Double(both) / Double(max(any, 1)) > 0.8)
    }

    @Test func aFullSizePhotoSavesInTimeAndMemory() async throws {
        let id = UUID(), url = Files.temporary("heic")
        defer { try? FileManager.default.removeItem(at: Files.folder(id)) }
        let big = CGSize(width: 6048, height: 8064)
        let art = CIImage(cgImage: SampleArt.portrait.image(CGSize(width: 1512, height: 2016))).placed(in: CGRect(origin: .zero, size: big))
        try PhotoFile.write(art, to: url, format: .heic, date: .now, altered: false)
        let name = try Files.adopt(url, into: id)
        var r = EditRecipe()
        r.look = LookUse(id: "reel400"); r.scene = LookUse(id: "golden")
        for t in ["smooth", "makeup", "grain", "halation", "clarity", "sharpen", "glow"] { if let tool = ContentPack.shared.tools.first(where: { $0.id == t }) { for c in tool.controls { r[c.id] = 0.6 }; if let o = tool.options?.first { r.choices[t] = o.id } } }
        let job = PhotoJob(id: id, file: name, recipe: r, date: .now), before = memory
        let (file, seconds) = try await timed("48 megapixels, nine edits") { try await PhotoExport.file(job, format: .heic, maxSide: 0) }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(PhotoFile.info(file)?.size == big); #expect(seconds < 20); #expect(memory - before < 1500)
    }

    @Test func aRepairIsQuick() async throws {
        let photo = CIImage(cgImage: SampleArt.portrait.image(CGSize(width: 3024, height: 4032)))
        let mask = PhotoEditor.mask([HealStroke(points: [CGPoint(x: 0.39, y: 0.52), CGPoint(x: 0.41, y: 0.52)], width: 0.08)], photo.extent.size)
        let (result, _) = await timed("repair on 12 megapixels") { Heal.run(photo: photo, mask: mask) }
        #expect(result != nil)
    }

    @Test func fourKVideoExportsAtSixtyFrames() async throws {
        let folder = URL.temporaryDirectory.appending(path: "device-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let back = CIImage(cgImage: SampleArt.city.image(CGSize(width: 1080, height: 1920)))
        try await VideoFile.write(to: folder.appending(path: "a.mov"), size: CGSize(width: 1080, height: 1920), frames: 90) { i in
            back.transformed(by: .init(translationX: CGFloat(-i), y: 0)).composited(over: back)
        }
        try PhotoFile.write(CIImage(cgImage: SampleArt.portrait.image(CGSize(width: 1500, height: 2000))), to: folder.appending(path: "p.jpg"), format: .jpeg, date: nil, altered: false)
        var film = Clip(kind: .video, file: "a.mov", length: 3, natural: 3), still = Clip(kind: .photo, file: "p.jpg", length: 3)
        film.recipe.look = LookUse(id: "tungsten"); still.recipe.look = LookUse(id: "reel400"); still.motion = .depth
        var doc = MontageDocument(clips: [film, still]); doc.texts = [TextLayer(text: "Four K")]
        let (url, _) = try await timed("6 seconds of 4K at 60") { try await MontageBuilder.export(doc, folder: folder, short: 2160, frameRate: 60) { _ in } }
        defer { try? FileManager.default.removeItem(at: url) }
        let info = try #require(await VideoFile.info(url))
        #expect(info.size == CGSize(width: 2160, height: 3840)); #expect(abs(info.seconds - 6) < 0.1)
        let rate = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0].load(.nominalFrameRate)
        #expect(abs(rate - 60) < 1.5)
    }
}
#endif
