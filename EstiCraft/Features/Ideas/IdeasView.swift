import SwiftUI

/// Looks to try and templates to fill.
struct IdeasView: View {
    let create: (Creation) -> Void
    @Environment(Prefs.self) private var prefs
    @State private var group = "Trending"
    @State private var template: TemplateSpec?
    @State private var look: Look?

    private static let groups = ["Trending", "Story", "Collage", "Carousel", "Video"]
    private var templates: [TemplateSpec] { ContentPack.shared.templates.filter { group == "Trending" ? $0.trend == true : $0.group == group } }

    /// Two columns, each card going to the shorter one.
    private var columns: [[TemplateSpec]] {
        var out: [[TemplateSpec]] = [[], []], tall = [0.0, 0.0]
        for t in templates { let i = tall[1] < tall[0] ? 1 : 0; out[i].append(t); tall[i] += 1 / t.ratio + 0.25 }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ideas").font(Theme.display(.title)).padding(.horizontal, 18).frame(height: 56)
                Text(prefs.taste == nil ? "Looks" : "Looks for you").font(.headline).padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) { ForEach(prefs.ranked(ContentPack.shared.looks).prefix(10)) { l in LookCard(look: l) { look = l } } }.padding(.horizontal, 18)
                }
                .scrollIndicators(.hidden).frame(height: 214)
                Text("Templates").font(.headline).padding(.horizontal, 18).padding(.top, 8)
                ChipRow(items: Self.groups.map { ($0, $0) }, selection: $group)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(0..<2, id: \.self) { i in LazyVStack(spacing: 18) { ForEach(columns[i]) { t in TemplateCard(template: t) { template = t } } } }
                }
                .padding(.horizontal, 18).padding(.bottom, 24)
            }
        }
        .background(Theme.paper)
        .sheet(item: $template) { t in TemplateDetail(template: t) { template = nil; later { create(.template(t)) } } }
        .sheet(item: $look) { l in LookStory(look: l) { look = nil; later { create(.photos(look: l.id)) } } }
    }

    private func later(_ action: @escaping () -> Void) { Task { try? await Task.sleep(for: .milliseconds(450)); action() } }
}

// MARK: - Looks

/// A sample picture in one look, drawn once and kept.
struct LookArt: View {
    let look: String
    var art: SampleArt
    var size = CGSize(width: 360, height: 460)
    @State private var image: UIImage?

    var body: some View {
        Group { if let image { Filled(image: image) } else { Theme.line } }
            .task(id: look) { image = await Self.draw(look, art, size) }.accessibilityHidden(true)
    }

    @concurrent nonisolated static func draw(_ look: String, _ art: SampleArt, _ size: CGSize) async -> UIImage? {
        var r = EditRecipe()
        if ContentPack.shared.look(look)?.parts == nil { r.look = LookUse(id: look) } else { r.camera = LookUse(id: look) }
        return Renderer.cgImage(Renderer.render(RenderSource(image: CIImage(cgImage: art.image(size))), r), colorSpace: Renderer.srgb).map { UIImage(cgImage: $0) }
    }

    /// A picture that suits the look's group.
    static func art(for look: Look) -> SampleArt {
        ["Clean": .coast, "Warm": .dunes, "Film": .city, "Soft": .bloom, "Night": .city, "Mono": .still][look.group] ?? .dunes
    }
}

private struct LookCard: View {
    let look: Look
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                LookArt(look: look.id, art: LookArt.art(for: look)).frame(width: 138, height: 172).overlay(alignment: .topTrailing) { if look.pro == true { ProTag().padding(6) } }
                Text(look.title).font(.subheadline.weight(.semibold))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier("story-\(look.id)")
    }
}

/// What a look does, with the original one drag away.
struct LookStory: View {
    let look: Look
    let use: () -> Void
    @State private var split = 0.5
    @State private var plain: UIImage?

    var body: some View {
        let art = LookArt.art(for: look)
        VStack(alignment: .leading, spacing: 16) {
            GeometryReader { geo in
                LookArt(look: look.id, art: art, size: CGSize(width: 780, height: 900))
                    .overlay(alignment: .leading) { if let plain { Filled(image: plain).frame(width: geo.size.width, height: geo.size.height).mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * split) } } }
                    .overlay { Rectangle().fill(.white).frame(width: 2).overlay { Image(systemName: "arrow.left.and.right").font(.footnote.weight(.bold)).foregroundStyle(.black).padding(9).background(.white, in: .circle) }.position(x: geo.size.width * split, y: geo.size.height / 2) }
                    .contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { split = min(max($0.location.x / geo.size.width, 0.02), 0.98) })
            }
            .frame(maxHeight: .infinity).accessibilityElement().accessibilityLabel("The same picture without and with \(look.title)")
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(look.title).font(Theme.display(.title)); if look.pro == true { ProTag() } }
                Text(look.story).fixedSize(horizontal: false, vertical: true)
                Text("Good for: \(look.best.prefix(1).lowercased() + look.best.dropFirst())").font(.subheadline).foregroundStyle(.secondary)
                Button("Try it on a photo", action: use).buttonStyle(.primary).padding(.top, 8).accessibilityIdentifier("try-look")
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .background(Theme.paper).closeButton().presentationDragIndicator(.visible)
        .task { plain = UIImage(cgImage: art.image(CGSize(width: 780, height: 900))) }
    }
}

// MARK: - Templates

/// Template pictures, drawn when first seen.
@Observable final class TemplateArt {
    static let shared = TemplateArt()
    private(set) var pages: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func draw(_ t: TemplateSpec, page: Int, width: CGFloat) async {
        let key = "\(t.id)-\(page)"
        guard !asked.contains(key) else { return }
        asked.insert(key)
        var doc = t.preview
        // Photos keep the same picture on every slide they touch.
        let pictures = await CanvasPictures.samples(doc, side: 420, offset: t.id.count)
        doc.elements = doc.elements(on: page)
        pages[key] = CanvasExport.picture(doc, page: page, width: width, pictures: pictures).map { UIImage(cgImage: $0) }
    }

    func image(_ t: TemplateSpec, page: Int = 0) -> UIImage? { pages["\(t.id)-\(page)"] }
}

extension TemplateSpec {
    var facts: String {
        let media = video != nil ? "\(mediaCount) clips or photos" : "\(mediaCount) photo\(mediaCount == 1 ? "" : "s")"
        return isCarousel ? "\(slides ?? 1) slides, \(media)" : media
    }
}

private struct TemplateCard: View {
    let template: TemplateSpec
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                Group { if let image = TemplateArt.shared.image(template) { Image(uiImage: image).resizable() } else { Color(hex: template.bg) } }
                    .aspectRatio(template.ratio, contentMode: .fit)
                    .overlay(alignment: .topTrailing) { if template.pro == true { ProTag().padding(6) } }
                    .overlay(alignment: .bottomLeading) { if template.video != nil { Image(systemName: "play.fill").font(.footnote).foregroundStyle(.white).padding(8).background(.black.opacity(0.55), in: .circle).padding(8) } }
                Text(template.title).font(.subheadline.weight(.semibold))
                Text(template.facts).font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier("template-\(template.id)")
        .task { await TemplateArt.shared.draw(template, page: 0, width: 540) }
    }
}

struct TemplateDetail: View {
    let template: TemplateSpec
    let use: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var paying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GeometryReader { geo in
                let size = Stage.fit(CGSize(width: template.ratio, height: 1), in: geo.size, inset: template.isCarousel ? 24 : 12).size
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(0..<(template.slides ?? 1), id: \.self) { i in
                            Group { if let image = TemplateArt.shared.image(template, page: i) { Image(uiImage: image).resizable() } else { Color(hex: template.bg) } }.frame(width: size.width, height: size.height)
                                .task { await TemplateArt.shared.draw(template, page: i, width: i == 0 ? 540 : 720) }
                        }
                    }
                    .scrollTargetLayout().padding(.horizontal, (geo.size.width - size.width) / 2).frame(height: geo.size.height)
                }
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).scrollDisabled(!template.isCarousel)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(template.title).font(Theme.display(.title2)); if template.pro == true { ProTag() } }
                Text(details).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(template.video != nil ? "Choose clips" : template.mediaCount == 1 ? "Choose a photo" : "Choose photos") { if template.pro == true && !store.isPro { paying = true } else { use() } }
                    .buttonStyle(.primary).padding(.top, 8).accessibilityIdentifier("use-template")
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .padding(.top, 24).background(Theme.paper).closeButton().presentationDragIndicator(.visible)
        .sheet(isPresented: $paying) { PaywallView(items: ["\(template.title) template"], finished: { if store.isPro { use() } }) }
    }

    private var details: String {
        var s = template.facts + "."
        if template.isCarousel { s += " Swipe to see how the slides join." }
        if template.usesCutout { s += " The subject is cut out for you." }
        if let look = template.look.flatMap({ ContentPack.shared.look($0) }) { s += " Comes with the \(look.title) look, which you can change." }
        return s
    }
}
