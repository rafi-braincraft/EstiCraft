#if DEBUG
import CoreImage
import Foundation

/// Launch arguments for UI tests and screenshots. `-seed dunes,portrait` puts those drawn photos in
/// the studio and `-demo <template id>` opens a template filled with them.
enum Demo {
    static func run(_ library: Library) async -> Project? {
        guard library.isEmpty else { return nil }
        for name in value("-seed")?.split(separator: ",") ?? [] { if let art = SampleArt(rawValue: String(name)) { _ = try? await library.addPhoto(await photo(art)) } }
        guard let demo = value("-demo"), let t = ContentPack.shared.templates.first(where: { $0.id == demo }) else { return nil }
        let id = UUID()
        if let v = t.video {
            var doc = t.montage()
            for n in 0..<v.clips {
                let media = n == 1 ? PickedMedia(url: await movie(), isVideo: true) : PickedMedia(url: await photo(.at(n)), isVideo: false)
                if var clip = await Clip.make(media, in: id, seconds: v.seconds) { clip.recipe.look = t.look.map { LookUse(id: $0) }; doc.clips.append(clip) }
            }
            return library.add(.montage, id: id, title: t.title, document: doc, size: CGSize(width: t.ratio, height: 1))
        }
        var doc = t.document(), files: [String] = []
        for n in 0..<t.mediaCount { if let name = try? Files.adopt(await photo(.at(t.usesCutout ? 5 : n)), into: id) { files.append(name) } }
        _ = doc.place(files)
        return library.add(.canvas, id: id, title: t.title, document: doc, size: CGSize(width: t.ratio, height: 1))
    }

    private static func value(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }

    @concurrent nonisolated private static func photo(_ art: SampleArt) async -> URL {
        let url = Files.temporary("jpg")
        try? PhotoFile.write(CIImage(cgImage: art.image(CGSize(width: 1200, height: 1600))), to: url, format: .jpeg, date: .now, altered: false)
        return url
    }

    /// Two seconds of a slow pan.
    @concurrent nonisolated private static func movie() async -> URL {
        let url = Files.temporary("mov"), wide = CIImage(cgImage: SampleArt.city.image(CGSize(width: 900, height: 960)))
        try? await VideoFile.write(to: url, size: CGSize(width: 540, height: 960), frames: 60) { i in wide.transformed(by: .init(translationX: -CGFloat(i) * 5, y: 0)) }
        return url
    }
}
#endif
