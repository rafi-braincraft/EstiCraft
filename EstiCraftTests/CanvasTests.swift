import CoreImage
import Testing
import UIKit
@testable import EstiCraft

struct CanvasTests {
    @Test func removingASlideClosesTheGap() {
        var d = CanvasDocument(slides: 3, elements: [0.1, 1.1, 2.1].map { CanvasElement(x: $0) })
        let last = d.elements[2].id
        d.removeSlide(1)
        #expect(d.slides == 2 && d.elements.count == 2)
        #expect(abs(d.elements.first { $0.id == last }!.x - 1.1) < 1e-9)
        d.removeSlide(0); d.removeSlide(0)
        #expect(d.slides == 1, "the last slide stays")
    }

    @Test func movingASlideTakesItsContentsAlong() {
        var d = CanvasDocument(slides: 3, elements: [0.1, 1.1, 2.1].map { CanvasElement(x: $0) })
        d.moveSlide(0, to: 2)
        #expect(d.elements.map { Int($0.midX) } == [2, 0, 1])
        for _ in 0..<40 { d.addSlide() }
        #expect(d.slides == CanvasDocument.maxSlides)
    }

    @Test func aPhotoAcrossTwoSlidesIsOnBoth() {
        let d = CanvasDocument(slides: 3, elements: [CanvasElement(x: 0.8, w: 0.4)])
        #expect(d.elements(on: 0).count == 1 && d.elements(on: 1).count == 1 && d.elements(on: 2).isEmpty)
    }

    @Test func templatesAreSound() {
        let all = ContentPack.shared.templates
        #expect(all.count >= 25)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.filter { $0.trend == true }.count == 5)
        for t in all {
            #expect((1...20).contains(t.slides ?? 1)); #expect(t.mediaCount > 0, "\(t.id) has nothing to fill")
            for i in t.items ?? [] {
                if i.t == "text" { #expect(Fonts.style(i.font ?? "grotesk").id == i.font ?? "grotesk", "\(t.id) uses an unknown font \(i.font ?? "")") }
                if i.t == "sticker" { #expect(Sticker.all.contains { $0.id == i.s }, "\(t.id) uses an unknown sticker \(i.s ?? "")") }
            }
            if let look = t.look { #expect(ContentPack.shared.look(look) != nil) }
            // Nobody should fill a free template and meet the paywall at the end.
            if t.pro != true { #expect(t.document().proItems().isEmpty, "\(t.id) is free but uses \(t.document().proItems())"); #expect(t.look.flatMap { ContentPack.shared.look($0)?.pro } != true) }
        }
    }

    @Test func slidesExportAtFullSizeAndJoinUp() async throws {
        let id = UUID(), url = Files.temporary("jpg")
        defer { try? FileManager.default.removeItem(at: Files.folder(id)) }
        try PhotoFile.write(CIImage(cgImage: SampleArt.dunes.image(CGSize(width: 1600, height: 1000))), to: url, format: .jpeg, date: nil, altered: false)
        let name = try Files.adopt(url, into: id)
        let d = CanvasDocument(ratio: 0.8, slides: 2, elements: [CanvasElement(x: 0, y: 0, w: 2, h: 1, photo: PhotoFill(file: name))])
        let files = try await CanvasExport.files(d, project: id, width: 1080, format: .jpeg, progress: SaveProgress())
        #expect(files.count == 2)
        let pages = files.compactMap { CIImage(contentsOf: $0) }
        #expect(pages.allSatisfy { $0.extent.size == CGSize(width: 1080, height: 1350) })
        // The right edge of one slide continues on the left edge of the next.
        func column(_ i: CIImage, _ x: CGFloat) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: 4 * 1350)
            Renderer.context.render(i, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: 0, width: 1, height: 1350), format: .RGBA8, colorSpace: Renderer.srgb)
            return px
        }
        let a = column(pages[0], 1079), b = column(pages[1], 0)
        #expect(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / a.count < 8, "the slides do not meet")
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    @Test func proItemsCanBeTakenOut() {
        var e = CanvasElement(); e.photo.recipe.look = LookUse(id: "neon")
        var t = CanvasElement(kind: .text); t.text = TextLayer(font: "futurax")
        var d = CanvasDocument(elements: [e, t])
        #expect(d.proItems() == ["Neon", "Pro font"])
        d.removeProItems(); #expect(d.proItems().isEmpty)
    }
}

struct FileTests {
    @Test(arguments: PhotoFormat.allCases) func photosKeepTheirDateAndSayWhenTheyWereAltered(_ format: PhotoFormat) throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000), image = CIImage(cgImage: SampleArt.still.image(CGSize(width: 300, height: 400)))
        for altered in [true, false] {
            let url = Files.temporary(format.ext); defer { try? FileManager.default.removeItem(at: url) }
            try PhotoFile.write(image, to: url, format: format, date: date, altered: altered)
            let info = try #require(PhotoFile.info(url))
            #expect(info.size == CGSize(width: 300, height: 400)); #expect(info.date == date)
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!, meta = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
            let label = meta.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "Iptc4xmpExt:DigitalSourceType" as CFString) } as String?
            #expect((label?.hasSuffix("algorithmicallyEnhanced") ?? false) == altered, "label was \(label ?? "missing")")
            let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            #expect(p?[kCGImagePropertyGPSDictionary] == nil)
        }
    }

    @Test func olderAndDamagedDocumentsStillOpen() throws {
        let old = Data(#"{"values":{"brightness.exposure":0.3},"look":{"id":"linen","amounts":{}},"future":1}"#.utf8)
        let r = try JSONDecoder().decode(EditRecipe.self, from: old)
        #expect(r.look?.id == "linen" && r.crop.isIdentity)
        let d = try JSONDecoder().decode(CanvasDocument.self, from: Data(#"{"slides":2}"#.utf8))
        #expect(d.slides == 2 && d.ratio == 0.8)
        let m = MontageDocument(clips: [Clip(kind: .photo, file: "a.jpg")], music: Music(file: "m.m4a", title: "M"))
        #expect(try JSONDecoder().decode(MontageDocument.self, from: JSON.encode(m)) == m)
    }

    @Test func undoAndRedoWalkBothWays() {
        var h = History<Int>(), v = 1
        h.mark(v); v = 2; h.mark(v); v = 3
        h.undo(&v); #expect(v == 2); h.undo(&v); #expect(v == 1); h.undo(&v); #expect(v == 1)
        h.redo(&v); h.redo(&v); #expect(v == 3)
        h.undo(&v); h.mark(v); v = 9; #expect(h.future.isEmpty)
    }

    @Test func lockedCropsKeepTheirShape() {
        let from = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        for d in [CGSize(width: 0.9, height: 0.1), CGSize(width: -0.9, height: 0), CGSize(width: 0.1, height: 0.9)] {
            let r = CropState.drag(from, corner: CGPoint(x: 1, y: 1), by: d, ratio: 0.8)
            #expect(abs(r.width / r.height - 0.8) < 0.001); #expect(r.minX >= 0 && r.minY >= 0 && r.maxX <= 1.0001 && r.maxY <= 1.0001)
        }
    }

    @Test func theTasteChosenMostWins() {
        #expect(OnboardingFile.taste(from: ["street", "minimal", "minimal"]) == "minimal")
        #expect(OnboardingFile.taste(from: ["street", "minimal"]) == "street"); #expect(OnboardingFile.taste(from: []) == nil)
        for c in OnboardingFile.shared.rounds.joined() { #expect(ContentPack.shared.look(c.look) != nil && SampleArt(rawValue: c.art) != nil); #expect(OnboardingFile.shared.tastes.contains { $0.id == c.taste }) }
    }

    @Test func bestShotsPrefersSharpPhotosAndGroupsRepeats() async throws {
        let art = CIImage(cgImage: SampleArt.city.image(CGSize(width: 600, height: 800)))
        let other = CIImage(cgImage: SampleArt.bloom.image(CGSize(width: 600, height: 800)))
        var media: [PickedMedia] = []
        for image in [art.soft(9), art, other] {
            let url = Files.temporary("jpg")
            try PhotoFile.write(image.cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800)), to: url, format: .jpeg, date: nil, altered: false); media.append(PickedMedia(url: url, isVideo: false))
        }
        let shots = await BestShots.rank(media) { _ in }
        #expect(shots.count == 3); #expect(shots[1].score > shots[0].score)
        #if !targetEnvironment(simulator)
        // The simulator has no neural engine and gives every picture nearly the same fingerprint.
        // Measured on a Mac: 0.02 to 0.07 for copies of one picture, 0.8 and more for different ones.
        #expect(shots[2].group != shots[1].group)
        #endif
        media.forEach { try? FileManager.default.removeItem(at: $0.url) }
    }
}
