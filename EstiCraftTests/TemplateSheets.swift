import SwiftUI
import Testing
@testable import EstiCraft

/// Every template and sticker on sheets for checking by eye. Runs only when `TEST_RUNNER_SHEETS` is set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SHEETS"] != nil), .serialized)
@MainActor struct TemplateSheets {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["SHEETS"] ?? NSTemporaryDirectory())

    private func save(_ view: some View, _ name: String) throws {
        let r = ImageRenderer(content: view.background(Color(white: 0.6)))
        r.scale = 1
        try r.uiImage?.jpegData(compressionQuality: 0.9)?.write(to: folder.appending(path: "\(name).jpg"))
    }

    private func pages(_ t: TemplateSpec, height: CGFloat) async -> some View {
        let doc = t.preview, art = await CanvasPictures.samples(doc, side: 420, offset: t.id.count)
        let images = (0..<doc.slides).compactMap { CanvasExport.picture(doc, page: $0, width: 540, pictures: art) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) { ForEach(images.indices, id: \.self) { Image(decorative: images[$0], scale: 1).resizable().frame(width: height * t.ratio, height: height) } }
            Text(t.id).font(.system(size: 13))
        }
    }

    @Test func singles() async throws {
        let all = ContentPack.shared.templates.filter { !$0.isCarousel }
        for (n, part) in [Array(all.prefix(10)), Array(all.dropFirst(10))].enumerated() {
            var cells: [AnyView] = []
            for t in part { cells.append(AnyView(await pages(t, height: 470))) }
            try save(VStack(alignment: .leading, spacing: 14) { ForEach(Array(stride(from: 0, to: cells.count, by: 5)), id: \.self) { i in HStack(alignment: .top, spacing: 14) { ForEach(i..<min(i + 5, cells.count), id: \.self) { cells[$0] } } } }.padding(14), "templates-\(n + 1)")
        }
    }

    @Test func carousels() async throws {
        var rows: [AnyView] = []
        for t in ContentPack.shared.templates where t.isCarousel { rows.append(AnyView(await pages(t, height: 400))) }
        for (n, part) in [Array(rows.prefix(4)), Array(rows.dropFirst(4))].enumerated() { try save(VStack(alignment: .leading, spacing: 14) { ForEach(part.indices, id: \.self) { part[$0] } }.padding(14), "carousels-\(n + 1)") }
    }

    @Test func stickers() throws {
        try save(LazyVGrid(columns: Array(repeating: GridItem(.fixed(140)), count: 6), spacing: 16) { ForEach(Sticker.all) { s in VStack { StickerView(name: s.id).aspectRatio(s.ratio, contentMode: .fit).frame(width: 120, height: 110); Text(s.title).font(.caption) } } }.padding(20).frame(width: 920), "stickers")
    }
}
