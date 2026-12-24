import PhotosUI
import SwiftUI

/// Something to make. Every way into the app ends up here.
enum Creation: Hashable, Identifiable {
    case photos(look: String? = nil), video, collage, bestShots, template(TemplateSpec)
    var id: Self { self }

    var limit: Int {
        switch self { case .photos: 50; case .video: 20; case .collage: 9; case .bestShots: 60; case let .template(t): max(t.mediaCount, 1) }
    }
    var types: PHPickerFilter {
        switch self { case .video: .any(of: [.images, .videos, .livePhotos]); case let .template(t) where t.video != nil: .any(of: [.images, .videos, .livePhotos]); default: .images }
    }
}

struct RootView: View {
    enum Tab { case studio, ideas }
    @Environment(Library.self) private var library
    @Environment(Prefs.self) private var prefs
    @State private var tab = Tab.studio
    @State private var creating = false
    @State private var making: Creation?
    @State private var picking = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var open: Project?
    @State private var shots: [PickedMedia]?
    @State private var camera = false
    @State private var selecting = false
    @State private var progress: String?
    @State private var problem: String?
    @State private var news: NewsFile?

    var body: some View {
        if prefs.onboarded { home } else { OnboardingView { prefs.seenNews = NewsFile.shared.version; prefs.onboarded = true }.transition(.opacity) }
    }

    private var home: some View {
        Group {
            switch tab {
            case .studio: StudioView(selecting: $selecting, open: { open = $0 }, create: start, sample: sample)
            case .ideas: IdeasView(create: start)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !selecting { bar } }
        .background(Theme.paper)
        .overlay { if let progress { VStack(spacing: 14) { ProgressView(); Text(progress).font(.subheadline).monospacedDigit() }.padding(24).background(.regularMaterial, in: .rect(cornerRadius: 8)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.25)).ignoresSafeArea() } }
        .sheet(isPresented: $creating) { CreateSheet(pick: { c in creating = false; after { start(c) } }, camera: { creating = false; after { camera = true } }, sample: { creating = false; after(sample) }) }
        .photosPicker(isPresented: $picking, selection: $picks, maxSelectionCount: making?.limit, selectionBehavior: .ordered, matching: making?.types ?? .images)
        .onChange(of: picks) { if !picks.isEmpty { let items = picks; picks = []; Task { await make(items) } } }
        .fullScreenCover(item: $open) { p in
            switch p.kind { case .photo: PhotoEditor(project: p); case .canvas: CanvasEditor(project: p); case .montage: MontageEditor(project: p) }
        }
        .fullScreenCover(isPresented: $camera) { CameraView { url in camera = false; if let url { after { add(url) } } }.ignoresSafeArea() }
        .sheet(isPresented: Binding { shots != nil } set: { if !$0 { shots = nil } }) { if let shots { BestShotsView(media: shots) { keep in self.shots = nil; Task { await addAll(keep, look: nil) } } } }
        .sheet(item: $news) { WhatsNewView(news: $0) }
        .errorAlert($problem)
        .onOpenURL { url in Task { await receive(url) } }
        .task { await arrive() }
    }

    private var bar: some View {
        HStack {
            item("Studio", "square.grid.3x3", .studio)
            Button { creating = true } label: { Image(systemName: "plus").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.ink).frame(width: 58, height: 44).background(Color.accentColor, in: .rect(cornerRadius: 7)) }
                .buttonStyle(.plain).accessibilityLabel("Create").accessibilityIdentifier("create")
            item("Ideas", "sparkles.rectangle.stack", .ideas)
        }
        .padding(.top, 8).padding(.bottom, 4).background(Theme.paper).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }

    private func item(_ title: String, _ icon: String, _ t: Tab) -> some View {
        Button { tab = t } label: { VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 19)).frame(height: 24); Text(title).font(.caption2.weight(.medium)) }.foregroundStyle(tab == t ? Color.accentColor : .secondary).frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityIdentifier("tab-\(title.lowercased())").accessibilityAddTraits(tab == t ? .isSelected : [])
    }

    // MARK: Making things

    /// A sheet has to be gone before the next one can appear.
    private func after(_ action: @escaping () -> Void) { Task { try? await Task.sleep(for: .milliseconds(450)); action() } }

    private func start(_ c: Creation) {
        if c == .collage { open = library.add(.canvas, title: "Collage", document: CanvasDocument(title: "Collage"), size: CGSize(width: 0.8, height: 1)); return }
        making = c; picking = true
    }

    private func make(_ items: [PhotosPickerItem]) async {
        guard let making else { return }
        let video: Bool = switch making { case .video: true; case let .template(t): t.video != nil; default: false }
        var media: [PickedMedia] = []
        for (i, item) in items.enumerated() {
            if items.count > 1 { progress = "Opening \(i + 1) of \(items.count)" }
            if let m = await PickedMedia.load(item, motion: video) { media.append(m) }
        }
        progress = nil
        guard !media.isEmpty else { problem = "Nothing could be opened. The files may still be downloading from iCloud."; return }
        switch making {
        case let .photos(look): await addAll(media, look: look)
        case .bestShots: shots = media
        case .video: await montage(MontageDocument(), media, seconds: nil, look: nil)
        case let .template(t):
            if let v = t.video { await montage(t.montage(), media, seconds: v.seconds, look: t.look) } else { collage(t, media) }
        case .collage: break
        }
    }

    private func addAll(_ media: [PickedMedia], look: String?) async {
        var added: [Project] = []
        for (i, m) in media.enumerated() where !m.isVideo {
            if media.count > 1 { progress = "Adding \(i + 1) of \(media.count)" }
            guard let p = try? await library.addPhoto(m.url) else { continue }
            if let look { var r = EditRecipe(); r.look = LookUse(id: look); library.update(p, r); await library.drawThumb(p) }
            added.append(p)
        }
        progress = nil
        if added.count < media.count { problem = added.isEmpty ? PhotoFile.Problem.unreadable.localizedDescription : "\(media.count - added.count) of \(media.count) photos could not be opened." }
        tab = .studio
        if added.count == 1 { open = added[0] }
    }

    private func montage(_ start: MontageDocument, _ media: [PickedMedia], seconds: Double?, look: String?) async {
        var doc = start
        let id = UUID()
        for m in media {
            guard var clip = await Clip.make(m, in: id, seconds: seconds) else { continue }
            if let look { clip.recipe.look = LookUse(id: look) }
            if clip.kind == .photo { clip.motion = [.push, .left, .pull, .right][doc.clips.count % 4] }
            doc.clips.append(clip)
        }
        guard !doc.clips.isEmpty else { problem = "None of these files could be opened."; return }
        open = library.add(.montage, id: id, title: doc.title, document: doc, size: CGSize(width: doc.ratio, height: 1))
    }

    private func collage(_ t: TemplateSpec, _ media: [PickedMedia]) {
        let id = UUID()
        var doc = t.document()
        _ = doc.place(media.compactMap { try? Files.adopt($0.url, into: id) })
        open = library.add(.canvas, id: id, title: t.title, document: doc, size: CGSize(width: t.ratio, height: 1))
    }

    private func add(_ url: URL) { Task { await addAll([PickedMedia(url: url, isVideo: false)], look: nil) } }

    private func sample() {
        let url = Files.temporary("jpg"), art = SampleArt.at(Int.random(in: 0..<SampleArt.allCases.count))
        guard (try? PhotoFile.write(CIImage(cgImage: art.image(CGSize(width: 1500, height: 2000))), to: url, format: .jpeg, date: .now, altered: false)) != nil else { return }
        add(url)
    }

    private func receive(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = Files.temporary(url.pathExtension)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { problem = PhotoFile.Problem.unreadable.localizedDescription; return }
        await addAll([PickedMedia(url: copy, isVideo: false)], look: nil)
    }

    private func arrive() async {
        if NewsFile.shared.version > prefs.seenNews { news = NewsFile.shared; prefs.seenNews = NewsFile.shared.version }
        #if DEBUG
        if let demo = await Demo.run(library) { open = demo }
        #endif
    }
}

struct CreateSheet: View {
    let pick: (Creation) -> Void
    let camera: () -> Void
    let sample: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What are you making?").font(Theme.display(.title2)).padding(.bottom, 12)
            row("Photo edit", "One photo or a whole roll", "photo", id: "photos") { pick(.photos()) }
            row("Video", "Clips, photos and music", "film.stack", id: "video") { pick(.video) }
            row("Collage", "A blank page, one slide or twenty", "rectangle.3.group", id: "collage") { pick(.collage) }
            row("Best shots", "Find the keepers among similar photos", "circle.dashed.inset.filled", id: "best") { pick(.bestShots) }
            if CameraView.isAvailable { row("Camera", "Take a photo now", "camera", id: "camera", action: camera) }
            row("Sample photo", "Try the tools without using your own", "paintbrush.pointed", id: "sample", action: sample)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Theme.paper)
        .presentationDetents([.height(CameraView.isAvailable ? 510 : 446)]).presentationDragIndicator(.visible)
    }

    private func row(_ title: String, _ detail: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 30).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(detail).font(.footnote).foregroundStyle(.secondary) }
                Spacer()
            }
            .frame(minHeight: 58).contentShape(.rect).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 0.5) }
        }
        .buttonStyle(.plain).accessibilityIdentifier("make-\(id)")
    }
}
