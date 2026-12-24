import PhotosUI
import SwiftUI

struct CanvasEditor: View {
    enum Panel: String, CaseIterable, Identifiable {
        case add, background, slides, shape
        var id: String { rawValue }
        var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var icon: String { switch self { case .add: "plus"; case .background: "square.fill.on.square"; case .slides: "rectangle.split.3x1"; case .shape: "aspectratio" } }
    }

    let project: Project
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var displayScale
    @Environment(Library.self) private var library
    @State private var doc: CanvasDocument
    @State private var history = History<CanvasDocument>()
    @State private var pictures = CanvasPictures()
    @State private var selected: UUID?
    @State private var panel = Panel.add
    @State private var slide: Int? = 0
    /// True while a drag moves the photo inside its frame instead of the frame itself.
    @State private var positioning = false
    @State private var picking = false
    @State private var picks: [PhotosPickerItem] = []
    /// The slot that asked for a photo. Nil adds a new one.
    @State private var slot: UUID?
    @State private var retouching: CanvasElement?
    @State private var saving: SaveRequest?
    @State private var notice: Notice?
    @State private var busy = false

    init(project: Project) {
        self.project = project
        _doc = State(initialValue: project.decode(CanvasDocument.self) ?? CanvasDocument())
    }

    private var index: Int? { doc.elements.firstIndex { $0.id == selected } }
    private var element: CanvasElement? { index.map { doc.elements[$0] } }

    var body: some View {
        VStack(spacing: 0) {
            EditorBar(canUndo: !history.past.isEmpty, canRedo: !history.future.isEmpty, undo: { history.undo(&doc); settle() }, redo: { history.redo(&doc); settle() }, close: close, save: save) {
                Button("Same look on every photo", systemImage: "camera.filters") { spread() }.disabled(element?.kind != .photo)
                Button("Clear empty photos", systemImage: "xmark.square") { change { $0.elements.removeAll { $0.kind == .photo && $0.photo.file == nil } } }.disabled(doc.emptySlots == 0)
            }
            stage
            controls.frame(height: 206)
            tabs
        }
        .background(Theme.ink).preferredColorScheme(.dark).statusBarHidden().notice($notice)
        .photosPicker(isPresented: $picking, selection: $picks, maxSelectionCount: slot == nil ? 1 : max(doc.emptySlots, 1), selectionBehavior: .ordered, matching: .images)
        .onChange(of: picks) { if !picks.isEmpty { Task { await place() } } }
        .onChange(of: phase) { if phase != .active { persist() } }
        .sheet(item: $saving) { SaveSheet(request: $0) }
        .fullScreenCover(item: $retouching) { e in retouch(e) }
    }

    // MARK: Stage

    private var stage: some View {
        GeometryReader { geo in
            let many = doc.slides > 1, fit = Stage.fit(CGSize(width: doc.ratio, height: 1), in: geo.size, inset: many ? 26 : 14).size
            let size = CGSize(width: fit.width.rounded(), height: fit.height.rounded()), side = (geo.size.width - size.width) / 2
            ScrollView(.horizontal) {
                CanvasArt(document: doc, slide: size, pictures: pictures.images, scale: displayScale, editing: true)
                    .overlay(alignment: .topLeading) { handles(size) }
                    .overlay { HStack(spacing: 0) { ForEach(0..<doc.slides, id: \.self) { i in Color.clear.frame(width: size.width).overlay(alignment: .trailing) { if i < doc.slides - 1 { Rectangle().fill(.black.opacity(0.35)).frame(width: 1) } } } }.scrollTargetLayout().allowsHitTesting(false) }
                    .padding(.horizontal, side).frame(height: geo.size.height)
            }
            .scrollTargetBehavior(.viewAligned).scrollPosition(id: $slide, anchor: .center).scrollIndicators(.hidden).scrollDisabled(selected != nil || !many)
            .background { Color.clear.contentShape(.rect).onTapGesture { select(nil) } }
            .overlay(alignment: .bottom) { if many { Text("\((slide ?? 0) + 1) / \(doc.slides)").font(Theme.mark).foregroundStyle(.secondary).padding(.bottom, 4) } }
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .task(id: doc) { await pictures.load(doc, project: project.id, width: size.width * displayScale) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("canvas")
    }

    private func handles(_ size: CGSize) -> some View {
        CanvasHandles(doc: $doc, selected: selected, positioning: positioning, slide: size, begin: { history.mark(doc) }, tap: tap)
    }

    private func tap(_ id: UUID?) {
        guard let id, let e = doc.elements.first(where: { $0.id == id }) else { select(nil); return }
        if e.kind == .photo, e.photo.file == nil { slot = id; picking = true; return }
        if selected == id { if e.kind == .photo { positioning.toggle() } } else { select(id) }
    }

    private func select(_ id: UUID?) { selected = id; positioning = false }

    // MARK: Panels

    @ViewBuilder private var controls: some View {
        if let element {
            switch element.kind {
            case .text:
                TextControls(text: Binding { self.element?.text ?? TextLayer() } set: { edit in update { $0.text = edit; $0.fitText(ratio: doc.ratio) } }, depth: false, began: { history.mark(doc) }, copy: duplicate, delete: remove, done: { select(nil) })
            case .sticker: StickerControls(element: elementBinding, began: { history.mark(doc) }, order: order, copy: duplicate, delete: remove, done: { select(nil) })
            case .photo:
                FrameControls(element: elementBinding, positioning: $positioning, noSubject: pictures.plain.contains(element.id), began: { history.mark(doc) }, replace: { slot = element.id; picking = true }, edit: { retouching = element }, order: order, copy: duplicate, delete: remove, done: { select(nil) })
            }
        } else {
            switch panel {
            case .add: AddPanel(empty: doc.emptySlots, fill: { slot = doc.photoSlots.first { $0.photo.file == nil }?.id; picking = true }, photo: { slot = nil; picking = true }, text: addText, sticker: addSticker)
            case .background: BackgroundPanel(fill: Binding { doc.fill } set: { doc.fill = $0 }, began: { history.mark(doc) })
            case .slides: SlidesPanel(doc: doc, pictures: pictures.images, current: slide ?? 0, go: { i in withAnimation(.snappy) { slide = i } }, change: change)
            case .shape: ShapePanel(ratio: doc.ratio) { r in change { $0.ratio = r } }
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Panel.allCases) { p in
                Button { select(nil); panel = p } label: {
                    VStack(spacing: 4) { Image(systemName: p.icon).font(.system(size: 18)).frame(height: 22); Text(p.title).font(.caption2) }
                        .foregroundStyle(selected == nil && panel == p ? Color.accentColor : .secondary).frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("panel-\(p.rawValue)").accessibilityAddTraits(selected == nil && panel == p ? .isSelected : [])
            }
        }
        .frame(height: 54).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }

    private var elementBinding: Binding<CanvasElement> { Binding { element ?? CanvasElement() } set: { new in update { $0 = new } } }

    // MARK: Changes

    private func change(_ edit: (inout CanvasDocument) -> Void) { history.mark(doc); edit(&doc); settle() }
    private func update(_ edit: (inout CanvasElement) -> Void) { if let index { edit(&doc.elements[index]) } }

    private func settle() {
        if index == nil { select(nil) }
        if (slide ?? 0) >= doc.slides { slide = doc.slides - 1 }
    }

    /// Centre of the slide on screen.
    private var here: Double { Double(slide ?? 0) + 0.5 }

    private func add(_ e: CanvasElement) { change { $0.elements.append(e) }; select(e.id) }

    private func addText() {
        let ink = RGB(doc.fill.color).luma > 0.5 ? "#1A1A1A" : "#FFFFFF"
        var e = CanvasElement(kind: .text, x: here - 0.4, y: 0.42, w: 0.8, h: 0.12, text: TextLayer(color: ink))
        e.fitText(ratio: doc.ratio); add(e)
    }

    private func addSticker(_ s: Sticker) {
        let w = s.ratio > 2.5 ? 0.6 : 0.3, h = w * doc.ratio / s.ratio
        add(CanvasElement(kind: .sticker, x: here - w / 2, y: 0.5 - h / 2, w: w, h: h, sticker: s.id))
    }

    private func duplicate() {
        guard var e = element else { return }
        e.id = UUID(); e.text?.id = UUID(); e.x += 0.04; e.y += 0.03; add(e)
    }

    private func remove() { let id = selected; change { $0.elements.removeAll { $0.id == id } }; select(nil) }

    private func order(_ toFront: Bool) {
        guard let index else { return }
        change { d in let e = d.elements.remove(at: index); d.elements.insert(e, at: toFront ? d.elements.count : 0) }
    }

    /// Copies the chosen photo's look and sliders to the rest.
    private func spread() {
        guard let recipe = element?.photo.recipe else { return }
        change { d in for i in d.elements.indices where d.elements[i].kind == .photo { d.elements[i].photo.recipe.paste(recipe) } }
        notice = Notice(text: "Every photo has this look now")
    }

    private func place() async {
        let items = picks; picks = []; busy = true
        defer { busy = false }
        var files: [String] = []
        for item in items {
            guard let media = await PickedMedia.load(item), PhotoFile.info(media.url) != nil, let name = try? Files.adopt(media.url, into: project.id) else { continue }
            files.append(name)
        }
        guard let first = files.first else { notice = Notice(text: "That photo could not be opened", symbol: "exclamationmark.triangle"); return }
        if let slot {
            change { d in
                guard let i = d.elements.firstIndex(where: { $0.id == slot }) else { return }
                d.elements[i].photo.file = first; d.elements[i].photo.zoom = 1; d.elements[i].photo.panX = 0; d.elements[i].photo.panY = 0
                d.elements[i].photo.recipe.crop = CropState()
                _ = d.place(Array(files.dropFirst()))
            }
        } else if let size = PhotoFile.info(project.url(first))?.size {
            let k = min(0.7 / size.width, 0.7 / doc.ratio / size.height), w = size.width * k, h = size.height * k * doc.ratio
            add(CanvasElement(x: here - w / 2, y: 0.5 - h / 2, w: w, h: h, photo: PhotoFill(file: first)))
        }
    }

    private func retouch(_ e: CanvasElement) -> some View {
        let job = PhotoJob(id: project.id, file: e.photo.file ?? "", recipe: e.photo.recipe, date: project.createdAt)
        return RecipeEditor(title: "Edit photo", recipe: e.photo.recipe, sections: [.looks, .cameras, .light, .effects, .adjust, .retouch, .crop], source: { await job.source(maxPixel: PhotoJob.previewSide) }, analysis: { await job.analysis() }) { r in
            change { d in if let i = d.elements.firstIndex(where: { $0.id == e.id }) { d.elements[i].photo.recipe = r } }
        }
    }

    // MARK: Saving

    private func persist() {
        library.update(project, doc)
        project.title = doc.title; project.width = doc.ratio; project.height = 1
    }

    private func close() {
        persist()
        if let cover = CanvasExport.picture(doc, page: 0, width: 420, pictures: pictures.images) { library.setThumb(project, cover) }
        // Photos that were replaced or removed are no longer needed once the history is gone.
        let used = Set(doc.photoSlots.compactMap(\.photo.file) + ["thumb.jpg"])
        for file in (try? FileManager.default.contentsOfDirectory(atPath: Files.folder(project.id).path)) ?? [] where !used.contains(file) { try? FileManager.default.removeItem(at: project.url(file)) }
        dismiss()
    }

    private func save() {
        select(nil); persist()
        guard !doc.photoSlots.contains(where: { $0.photo.file != nil }) || doc.emptySlots == 0 else { notice = Notice(text: "\(doc.emptySlots) photos are still empty. Fill them or clear them from the menu.", symbol: "photo.badge.plus"); return }
        saving = SaveRequest(kind: .pages, count: doc.slides, proItems: doc.proItems(), removePro: { change { $0.removeProItems() }; persist() },
                             make: { options, progress in try await CanvasExport.files(doc, project: project.id, format: options.format, progress: progress) }, saved: { project.savedAt = .now; library.save() })
    }
}

extension CanvasElement {
    /// Makes the frame as tall as its words, keeping the middle where it is.
    mutating func fitText(ratio: Double) {
        guard let text else { return }
        let w = 720.0, slide = CGSize(width: w, height: w / ratio)
        guard let art = TextRaster.image(text, short: min(slide.width, slide.height), wrap: self.w * w) else { return }
        let tall = max(Double(art.height) / slide.height, 0.03), mid = midY
        h = tall; y = mid - tall / 2
    }
}

// MARK: - Handles

/// Selection outline, drag, pinch, turn and resize for everything on the canvas.
private struct CanvasHandles: View {
    @Binding var doc: CanvasDocument
    let selected: UUID?
    let positioning: Bool
    let slide: CGSize
    let begin: () -> Void
    let tap: (UUID?) -> Void
    @State private var moving = Grip<CanvasElement>()
    @State private var scaling = Grip<CanvasElement>()
    @State private var turning = Grip<Double>()
    @State private var guideX: Double?
    @State private var guideY: Double?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture { tap(nil) }
            ForEach(doc.elements) { e in
                let on = selected == e.id, w = max(e.w * slide.width, 30), h = max(e.h * slide.height, 30)
                Color.clear.contentShape(.rect).frame(width: w, height: h)
                    .onTapGesture { tap(e.id) }
                    .highPriorityGesture(move(e), including: on ? .all : .subviews)
                    .overlay { if on { Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: positioning ? [6, 4] : [])).allowsHitTesting(false) } }
                    .overlay(alignment: .bottomTrailing) { if on && !positioning { Circle().fill(Color.accentColor).frame(width: 14, height: 14).hitArea().offset(x: 22, y: 22).gesture(resize(e)).accessibilityLabel("Resize") } }
                    .rotationEffect(.degrees(e.rotation)).position(x: e.midX * slide.width, y: e.midY * slide.height)
                    .accessibilityElement().accessibilityLabel(label(e)).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("element-\(e.kind.rawValue)")
                    .accessibilityAction { tap(e.id) }
            }
            if let guideX { Rectangle().fill(Color.accentColor).frame(width: 1, height: slide.height).offset(x: guideX * slide.width).allowsHitTesting(false) }
            if let guideY { Rectangle().fill(Color.accentColor).frame(width: slide.width * CGFloat(doc.slides), height: 1).offset(y: guideY * slide.height).allowsHitTesting(false) }
        }
        .frame(width: slide.width * CGFloat(doc.slides), height: slide.height)
        .simultaneousGesture(pinch, including: selected == nil ? .subviews : .all).simultaneousGesture(turn, including: selected == nil || positioning ? .subviews : .all)
    }

    private func label(_ e: CanvasElement) -> String {
        switch e.kind {
        case .photo: e.photo.file == nil ? "Empty photo, add one" : "Photo"
        case .text: "Text: \(e.text?.text ?? "")"
        case .sticker: Sticker.named(e.sticker ?? "").title + " sticker"
        }
    }

    /// Two fingers move, scale and turn at once. Together they make one step to undo.
    private func change(new: Bool, _ edit: (inout CanvasElement) -> Void) {
        guard let i = doc.elements.firstIndex(where: { $0.id == selected }) else { return }
        if new, moving.isIdle, scaling.isIdle, turning.isIdle { begin() }
        edit(&doc.elements[i])
    }

    private func release() { moving.release(); guideX = nil; guideY = nil }

    private func move(_ e: CanvasElement) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { g in
            let dx = g.translation.width / slide.width, dy = g.translation.height / slide.height
            change(new: moving.isNew(g.startLocation)) { now in
                let was = moving.hold(now, g.startLocation)
                if positioning {
                    now.photo.panX = min(max(was.photo.panX + dx * 2.4 / was.w, -1), 1); now.photo.panY = min(max(was.photo.panY + dy * 2.4 / was.h, -1), 1)
                    return
                }
                var x = was.midX + dx, y = was.midY + dy
                let middle = x.rounded(.down) + 0.5
                guideX = abs(x - middle) < 0.014 ? middle : nil; guideY = abs(y - 0.5) < 0.012 ? 0.5 : nil
                if let guideX { x = guideX }; if let guideY { y = guideY }
                now.x = min(max(x, 0), Double(doc.slides)) - now.w / 2; now.y = min(max(y, 0), 1) - now.h / 2
            }
        }.onEnded { _ in release() }
    }

    private var pinch: some Gesture {
        MagnifyGesture().onChanged { g in
            change(new: scaling.isNew(g.startLocation)) { now in
                let was = scaling.hold(now, g.startLocation)
                if positioning { now.photo.zoom = min(max(was.photo.zoom * g.magnification, 1), 5) } else { now.scale(from: was, by: min(max(g.magnification, 0.1), 8)) }
            }
        }.onEnded { _ in scaling.release() }
    }

    private var turn: some Gesture {
        RotateGesture().onChanged { g in
            change(new: turning.isNew(g.startLocation)) { now in
                let a = turning.hold(now.rotation, g.startLocation) + g.rotation.degrees, square = (a / 90).rounded() * 90
                now.rotation = abs(a - square) < 3 ? square : a
            }
        }.onEnded { _ in turning.release() }
    }

    /// Photos change shape freely. Words and stickers keep theirs.
    private func resize(_ e: CanvasElement) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
            let a = -e.rotation * .pi / 180, dx = (g.translation.width * cos(a) - g.translation.height * sin(a)) / slide.width, dy = (g.translation.width * sin(a) + g.translation.height * cos(a)) / slide.height
            change(new: moving.isNew(g.startLocation)) { now in
                let was = moving.hold(now, g.startLocation)
                if was.kind == .photo && !was.photo.cutout { now.w = max(was.w + dx, 0.08); now.h = max(was.h + dy, 0.05) } else { now.scale(from: was, by: max(1 + (dx / was.w + dy / was.h), 0.1), corner: true) }
            }
        }.onEnded { _ in release() }
    }
}

private extension CanvasElement {
    mutating func scale(from was: CanvasElement, by k: Double, corner: Bool = false) {
        // The middle stays where it is now, because a finger may be moving it at the same time.
        let k = max(k, 0.05 / was.w), middle = (midX, midY)
        w = was.w * k; h = was.h * k
        if !corner { x = middle.0 - w / 2; y = middle.1 - h / 2 }
        if let size = was.text?.size { text?.size = size * k }
    }
}
