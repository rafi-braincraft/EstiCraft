import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MontageEditor: View {
    enum Panel: String, CaseIterable, Identifiable {
        case clips, layout, music, text, shape
        var id: String { rawValue }
        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var icon: String { switch self { case .clips: "film.stack"; case .layout: "rectangle.3.group"; case .music: "music.note"; case .text: "textformat"; case .shape: "aspectratio" } }
    }

    let project: Project
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(Library.self) private var library
    @State private var doc: MontageDocument
    @State private var history = History<MontageDocument>()
    @State private var player = MontagePlayer()
    @State private var frames = ClipFrames()
    @State private var words: EditSession
    @State private var panel = Panel.clips
    @State private var selected: UUID?
    @State private var trimStart: Clip?
    @State private var picking = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var replacing: UUID?
    @State private var choosingMusic = false
    @State private var grading: Grading?
    @State private var saving: SaveRequest?
    @State private var notice: Notice?
    @State private var problem: String?
    @State private var importing = false

    private struct Grading: Identifiable { var clip: Clip; var time: Double; var id: UUID { clip.id } }

    init(project: Project) {
        self.project = project
        let doc = project.decode(MontageDocument.self) ?? MontageDocument()
        var recipe = EditRecipe(); recipe.texts = doc.texts
        _doc = State(initialValue: doc); _words = State(initialValue: EditSession(recipe, sections: [.text]))
    }

    private var folder: URL { Files.folder(project.id) }
    private var clip: Clip? { doc.clips.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            EditorBar(canUndo: !history.past.isEmpty, canRedo: !history.future.isEmpty, undo: { history.undo(&doc); settle() }, redo: { history.redo(&doc); settle() }, close: close, save: save) {
                Button("Reverse the order", systemImage: "arrow.left.arrow.right") { change { $0.clips.reverse() } }.disabled(doc.clips.count < 2)
                Button("Remove every look", systemImage: "camera.filters", role: .destructive) { change { d in for i in d.clips.indices { d.clips[i].recipe = EditRecipe() } } }
            }
            screen
            transport
            Timeline(doc: doc, time: player.time, selected: selected, frames: frames, seek: { player.pause(); player.seek($0) }, select: pick, trim: trim)
            controls.frame(height: 172)
            tabs
        }
        .background(Theme.ink).preferredColorScheme(.dark).statusBarHidden().notice($notice).errorAlert($problem)
        .photosPicker(isPresented: $picking, selection: $picks, maxSelectionCount: replacing == nil ? 20 : 1, selectionBehavior: .ordered, matching: .any(of: [.images, .videos, .livePhotos]))
        .fileImporter(isPresented: $choosingMusic, allowedContentTypes: [.audio]) { addMusic($0) }
        .onChange(of: picks) { if !picks.isEmpty { Task { await place() } } }
        .onChange(of: words.recipe.texts) { if words.recipe.texts != doc.texts { doc.texts = words.recipe.texts } }
        .onChange(of: player.problem) { if let p = player.problem { problem = p; player.problem = nil } }
        .onChange(of: phase) { if phase != .active { player.pause(); persist() } }
        .onAppear { words.marked = { history.mark(doc) } }
        .task(id: doc) { await player.show(doc, folder: folder); await frames.load(doc.clips, folder: folder) }
        .sheet(item: $saving) { SaveSheet(request: $0) }
        .fullScreenCover(item: $grading) { look($0) }
    }

    // MARK: Stage

    private var screen: some View {
        GeometryReader { geo in
            let rect = Stage.fit(CGSize(width: doc.ratio, height: 1), in: geo.size, inset: 6)
            ZStack {
                if doc.clips.isEmpty {
                    Button { replacing = nil; picking = true } label: { VStack(spacing: 10) { Image(systemName: "film.stack").font(.largeTitle); Text("Add clips and photos").font(.headline) }.frame(width: rect.width, height: rect.height).background(Theme.panel).contentShape(.rect) }.buttonStyle(.plain)
                } else {
                    PlayerView(player: player.player).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY).onTapGesture { player.toggle() }
                        .accessibilityElement().accessibilityLabel("Video preview").accessibilityIdentifier("player")
                }
                if panel == .text && selected == nil { TextOverlay(session: words, frame: rect) }
                if importing || player.building { ProgressView().controlSize(.large) }
            }
        }
    }

    private var transport: some View {
        HStack {
            Text(stamp(player.time)).foregroundStyle(.primary)
            Spacer()
            Button(player.playing ? "Pause" : "Play", systemImage: player.playing ? "pause.fill" : "play.fill") { player.toggle() }.labelStyle(.iconOnly).font(.title3).hitArea().disabled(doc.clips.isEmpty).accessibilityIdentifier("play")
            Spacer()
            Text(stamp(doc.duration)).foregroundStyle(.secondary)
        }
        .font(Theme.mark).tint(.primary).padding(.horizontal, 20).frame(height: 44)
    }

    private func stamp(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }

    // MARK: Panels

    @ViewBuilder private var controls: some View {
        if let clip {
            ClipControls(clip: Binding { self.clip ?? clip } set: { new in if let i = doc.clips.firstIndex(where: { $0.id == new.id }) { doc.clips[i] = new } }, sequence: doc.layout == .sequence, began: { history.mark(doc) }, action: act)
        } else {
            switch panel {
            case .clips:
                VStack(spacing: 12) {
                    Button("Add clips", systemImage: "plus") { replacing = nil; picking = true }.buttonStyle(.quiet(wide: false)).accessibilityIdentifier("add-clips")
                    Text(doc.clips.isEmpty ? "Videos, photos and Live Photos." : "Tap a clip to trim it, change its speed or give it a look.").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxHeight: .infinity)
            case .layout: LayoutPanel(doc: doc, change: change)
            case .music: MusicPanel(music: $doc.music, began: { history.mark(doc) }) { choosingMusic = true }
            case .text: TextPanel(session: words)
            case .shape: ShapePanel(ratio: doc.ratio) { r in change { $0.ratio = r } }
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Panel.allCases) { p in
                let on = selected == nil && panel == p
                Button { selected = nil; words.textID = nil; panel = p } label: {
                    VStack(spacing: 4) { Image(systemName: p.icon).font(.system(size: 18)).frame(height: 22); Text(p.title).font(.caption2) }.foregroundStyle(on ? Color.accentColor : .secondary).frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("panel-\(p.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 54).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }

    // MARK: Changes

    private func change(_ edit: (inout MontageDocument) -> Void) { history.mark(doc); edit(&doc); settle() }

    private func settle() {
        if clip == nil { selected = nil }
        if words.recipe.texts != doc.texts { words.recipe.texts = doc.texts; if words.text == nil { words.textID = nil } }
    }

    private func pick(_ id: UUID?) {
        selected = id
        guard let id, doc.layout == .sequence, doc.clip(at: player.time)?.id != id else { return }
        player.pause(); player.seek(doc.start(of: id) + 0.01)
    }

    private func trim(_ id: UUID, _ seconds: Double, _ left: Bool, _ first: Bool) {
        guard let i = doc.clips.firstIndex(where: { $0.id == id }) else { return }
        if first { trimStart = doc.clips[i]; history.mark(doc); player.pause() }
        guard let was = trimStart else { return }
        let d = seconds * was.speed, photo = was.kind == .photo, shortest = 0.3 * was.speed
        if left {
            // Photos have no hidden part, so their left edge only changes the length.
            let to = photo ? min(max(-d, shortest - was.length), 10 - was.length) : min(max(d, -was.start), was.length - shortest)
            if photo { doc.clips[i].length = was.length + to } else { doc.clips[i].start = was.start + to; doc.clips[i].length = was.length - to }
        } else { doc.clips[i].length = min(max(was.length + d, shortest), photo ? 10 : was.natural - was.start) }
    }

    private func act(_ action: ClipControls.Action) {
        guard let clip, let i = doc.clips.firstIndex(of: clip) else { return }
        switch action {
        case .split:
            let before = doc
            if doc.split(at: player.time) { let after = doc; doc = before; change { $0 = after }; selected = doc.clips[i].id } else { notice = Notice(text: "Move the needle further into the clip to split it", symbol: "scissors") }
        case .look: player.pause(); grading = Grading(clip: clip, time: max(player.time - doc.start(of: clip.id), 0))
        case .replace: replacing = clip.id; picking = true
        case .freeze: Task { await freeze(clip, i) }
        case .left: if i > 0 { change { $0.clips.swapAt(i, i - 1) } }
        case .right: if i < doc.clips.count - 1 { change { $0.clips.swapAt(i, i + 1) } }
        case .copy: change { d in var c = clip; c.id = UUID(); d.clips.insert(c, at: i + 1) }
        case .delete: change { $0.clips.remove(at: i) }
        }
    }

    /// Turns the frame under the needle into a photo clip. Also how a Live Photo becomes a still.
    private func freeze(_ clip: Clip, _ i: Int) async {
        let into = min(max((player.time - doc.start(of: clip.id)) * clip.speed, 0), clip.length)
        guard let cg = await VideoFile.frames(project.url(clip.file), at: [clip.start + into], maxSide: 4096).first else { return }
        let url = Files.temporary("heic")
        guard (try? PhotoFile.write(CIImage(cgImage: cg), to: url, format: .heic, date: nil, altered: false)) != nil, let name = try? Files.adopt(url, into: project.id) else { return }
        change { d in
            guard let i = d.clips.firstIndex(where: { $0.id == clip.id }) else { return }
            d.clips[i].kind = .photo; d.clips[i].file = name; d.clips[i].start = 0; d.clips[i].length = 2; d.clips[i].speed = 1; d.clips[i].motion = .still
        }
    }

    private func place() async {
        let items = picks; picks = []; importing = true
        defer { importing = false }
        var clips: [Clip] = []
        for item in items { if let media = await PickedMedia.load(item, motion: true), let clip = await Clip.make(media, in: project.id) { clips.append(clip) } }
        guard !clips.isEmpty else { problem = "Nothing could be added. The files may be damaged or still downloading from iCloud."; return }
        if clips.count < items.count { notice = Notice(text: "\(items.count - clips.count) could not be opened", symbol: "exclamationmark.triangle") }
        if let id = replacing, let i = doc.clips.firstIndex(where: { $0.id == id }) {
            var new = clips[0], old = doc.clips[i]
            new.id = id; new.recipe = old.recipe; new.motion = old.motion; new.volume = old.volume
            new.length = new.kind == .photo ? min(old.duration, 10) : min(old.duration * new.speed, new.natural)
            old = new; change { $0.clips[i] = old }
        } else {
            let at = clip.flatMap { doc.clips.firstIndex(of: $0) }.map { $0 + 1 } ?? doc.clips.count
            change { $0.clips.insert(contentsOf: clips, at: at) }
        }
        replacing = nil
    }

    private func addMusic(_ result: Result<URL, any Error>) {
        guard case let .success(url) = result else { return }
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        let copy = Files.temporary(url.pathExtension)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil, let name = try? Files.adopt(copy, into: project.id) else { problem = "This track could not be opened."; return }
        change { $0.music = Music(file: name, title: url.deletingPathExtension().lastPathComponent) }
    }

    private func look(_ g: Grading) -> some View {
        let url = project.url(g.clip.file), clip = g.clip
        return RecipeEditor(title: "Clip look", recipe: clip.recipe, sections: EditSection.video, source: {
            let cg = clip.kind == .photo ? PhotoFile.decode(url, maxPixel: 1280) : await VideoFile.frames(url, at: [clip.start + min(g.time * clip.speed, clip.length)], maxSide: 1280).first
            return cg.map { RenderSource(image: CIImage(cgImage: $0), isVideo: true) }
        }, applyAll: { r in change { d in for i in d.clips.indices { d.clips[i].recipe = r } }; notice = Notice(text: "Every clip has this look now") }) { r in
            change { d in if let i = d.clips.firstIndex(where: { $0.id == clip.id }) { d.clips[i].recipe = r } }
        }
    }

    // MARK: Saving

    private func persist() {
        library.update(project, doc)
        project.title = doc.title; project.width = doc.ratio; project.height = 1; project.duration = doc.duration
    }

    private func close() {
        persist(); player.pause()
        Task {
            if let cover = await player.frame(at: min(0.4, doc.duration / 2), maxSide: 560) { library.setThumb(project, cover) }
            player.stop()
            let used = Set(doc.clips.map(\.file) + [doc.music?.file, "thumb.jpg"].compactMap { $0 })
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !used.contains(file) { try? FileManager.default.removeItem(at: project.url(file)) }
            dismiss()
        }
    }

    private func save() {
        guard !doc.clips.isEmpty else { notice = Notice(text: "Add at least one clip first", symbol: "film.stack"); return }
        player.pause(); persist()
        saving = SaveRequest(kind: .video, proItems: doc.proItems(), removePro: { change { $0.removeProItems() }; persist() }, make: { options, progress in
            [try await MontageBuilder.export(doc, folder: folder, short: options.videoSide, frameRate: options.frameRate) { p in Task { @MainActor in progress.value = p } }]
        }, saved: { project.savedAt = .now; library.save() })
    }
}

extension Clip {
    /// Moves a picked file into the project and measures it. `seconds` shortens long videos to their middle.
    static func make(_ media: PickedMedia, in project: UUID, seconds: Double? = nil) async -> Clip? {
        if media.isVideo {
            guard let info = await VideoFile.info(media.url), info.seconds > 0.1, let name = try? Files.adopt(media.url, into: project) else { return nil }
            let length = min(info.seconds, seconds ?? info.seconds)
            return Clip(kind: .video, file: name, start: (info.seconds - length) / 2, length: length, natural: info.seconds)
        }
        guard PhotoFile.info(media.url) != nil, let name = try? Files.adopt(media.url, into: project) else { return nil }
        return Clip(kind: .photo, file: name, length: seconds ?? 3)
    }
}

// MARK: - Panels

struct ClipControls: View {
    enum Action { case split, look, replace, freeze, left, right, copy, delete }
    enum Tool { case speed, volume, motion, length }
    static let speeds = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4]
    @Binding var clip: Clip
    let sequence: Bool
    let began: () -> Void
    let action: (Action) -> Void
    @State private var tool: Tool?

    private var shown: Tool { clip.kind == .photo ? (tool == .length ? .length : .motion) : (tool == .volume ? .volume : .speed) }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                switch shown {
                case .speed: ChipRow(items: Self.speeds.map { ($0, "\($0.formatted())×") }, selection: Binding { clip.speed } set: { began(); clip.speed = $0 })
                case .volume: Ruler(title: "Volume", value: $clip.volume, reset: 1, began: began)
                case .motion: ChipRow(items: Motion.allCases.map { ($0, $0.title) }, selection: Binding { clip.motion } set: { began(); clip.motion = $0 })
                case .length: Ruler(title: "Length", value: Binding { clip.length / 10 } set: { clip.length = max($0 * 10, 0.3) }, range: 0.03...1, reset: 0.3, began: began) { String(format: "%.1f s", $0 * 10) }
                }
            }
            .frame(height: 84)
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    if sequence { button("Split", "scissors") { action(.split) }.accessibilityIdentifier("clip-split") }
                    button("Look", "camera.filters") { action(.look) }.accessibilityIdentifier("clip-look")
                    if clip.kind == .video {
                        button("Speed", "gauge.with.dots.needle.67percent", on: shown == .speed) { tool = .speed }
                        button("Volume", clip.volume == 0 ? "speaker.slash" : "speaker.wave.2", on: shown == .volume) { tool = .volume }
                        button("Freeze", "camera.metering.center.weighted") { action(.freeze) }
                    } else {
                        button("Motion", "move.3d", on: shown == .motion) { tool = .motion }
                        button("Length", "timer", on: shown == .length) { tool = .length }
                    }
                    button("Replace", "arrow.triangle.2.circlepath") { action(.replace) }
                    button("Earlier", "arrow.left") { action(.left) }
                    button("Later", "arrow.right") { action(.right) }
                    button("Copy", "plus.square.on.square") { action(.copy) }
                    button("Delete", "trash") { action(.delete) }.accessibilityIdentifier("clip-delete")
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func button(_ title: String, _ icon: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(spacing: 6) { Image(systemName: icon).font(.system(size: 18)).frame(height: 22); Text(title).font(.caption2) }.foregroundStyle(on ? Color.accentColor : .primary).frame(minWidth: 60, minHeight: 56).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct LayoutPanel: View {
    let doc: MontageDocument
    let change: ((inout MontageDocument) -> Void) -> Void
    private static let all: [(MontageDocument.Layout, String, String)] = [(.sequence, "One by one", "rectangle.portrait"), (.stack, "Stacked", "rectangle.split.1x2"), (.booth, "Photobooth", "rectangle.split.1x2.fill")]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(Self.all, id: \.0) { layout, title, icon in
                    let on = doc.layout == layout
                    Button { change { $0.layout = layout } } label: { VStack(spacing: 8) { Image(systemName: icon).font(.title2); Text(title).font(.caption) }.frame(maxWidth: .infinity, minHeight: 72).background(Color.primary.opacity(on ? 0.16 : 0.06), in: .rect(cornerRadius: 6)).foregroundStyle(on ? Color.primary : .secondary).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityIdentifier("layout-\(layout.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 18)
            if doc.layout == .sequence { Text("Clips play one after another.").font(.footnote).foregroundStyle(.secondary).frame(height: 56) }
            else { Swatches(color: Binding { doc.background } set: { c in if let c { change { $0.background = c } } }, allowsNone: false) }
        }
    }
}

private struct MusicPanel: View {
    @Binding var music: Music?
    let began: () -> Void
    let choose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let music {
                HStack { Image(systemName: "music.note"); Text(music.title).lineLimit(1); Spacer(); Button("Change", action: choose); Button("Remove", role: .destructive) { began(); self.music = nil }.padding(.leading, 10) }.font(.subheadline).buttonStyle(.borderless).padding(.horizontal, 20).frame(height: 44)
                Ruler(title: "Volume", value: Binding { self.music?.volume ?? 0 } set: { self.music?.volume = $0 }, reset: 0.8, began: began)
                Stepper("Starts at \(Duration.seconds(music.start).formatted(.time(pattern: .minuteSecond)))", value: Binding { self.music?.start ?? 0 } set: { began(); self.music?.start = $0 }, in: 0...600, step: 5).font(.footnote).padding(.horizontal, 20)
            } else {
                Button("Choose a track", systemImage: "music.note", action: choose).buttonStyle(.quiet(wide: false))
                Text("From the Files app. Use music you have the right to share.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: .infinity)
    }
}
