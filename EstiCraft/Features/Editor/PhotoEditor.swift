import CoreImage
import SwiftUI

struct PhotoEditor: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(Library.self) private var library
    @State private var session: EditSession
    @State private var saving: SaveRequest?
    @State private var healing = false
    @State private var notice: Notice?
    @State private var problem: String?

    init(project: Project) {
        self.project = project
        _session = State(initialValue: EditSession(project.recipe))
    }

    var body: some View {
        VStack(spacing: 0) {
            EditorBar(session: session, canUndo: !session.history.past.isEmpty, canRedo: !session.history.future.isEmpty, undo: session.undo, redo: session.redo, close: close, save: save) {
                Button("Copy edits", systemImage: "doc.on.doc") { library.clipboard = session.recipe.transferable; notice = Notice(text: "Edits copied") }.disabled(session.recipe.transferable.isUntouched)
                Button("Paste edits", systemImage: "doc.on.clipboard") { if let c = library.clipboard { session.change { $0.paste(c) } } }.disabled(library.clipboard == nil)
                Button("Remove all edits", systemImage: "arrow.counterclockwise", role: .destructive) { session.change { $0 = EditRecipe() }; session.textID = nil }.disabled(session.recipe.isUntouched)
            }
            Stage(session: session, heal: heal)
                .overlay {
                    if session.source == nil && problem == nil { ProgressView().controlSize(.large) }
                    if healing { Label("Removing…", systemImage: "bandage").font(.subheadline.weight(.semibold)).padding(12).background(.black.opacity(0.7), in: .rect(cornerRadius: 6)) }
                }
                .allowsHitTesting(!healing)
            RecipePanel(session: session)
        }
        .background(Theme.ink).preferredColorScheme(.dark).statusBarHidden()
        .notice($notice).errorAlert($problem)
        .task { await open() }
        .onChange(of: phase) { if phase != .active { persist() } }
        .sheet(item: $saving) { SaveSheet(request: $0) }
    }

    private func open() async {
        guard session.source == nil, let job = library.job(project, recipe: session.recipe) else { return }
        guard let source = await job.source(maxPixel: PhotoJob.previewSide) else { problem = PhotoFile.Problem.unreadable.localizedDescription; return }
        session.source = source
        session.setAnalysis(await job.analysis())
    }

    private func persist() { library.update(project, session.recipe, edited: !session.recipe.isUntouched) }

    private func close() {
        persist()
        // Repairs that were undone are no longer needed once the history is gone.
        let used = Set(session.recipe.patches.map(\.file))
        for file in session.source?.patches.keys.filter({ !used.contains($0) }) ?? [] { try? FileManager.default.removeItem(at: project.url(file)) }
        let project = project, library = library
        Task { await library.drawThumb(project) }
        dismiss()
    }

    private func save() {
        persist()
        saving = SaveRequest(kind: .photo, count: 1, proItems: session.recipe.proItems(), removePro: { session.change { $0.removeProItems() }; persist() },
                             make: { options, _ in
                                 guard let job = library.job(project, recipe: session.recipe) else { throw PhotoFile.Problem.unreadable }
                                 return [try await PhotoExport.file(job, format: options.format, maxSide: options.maxSide)]
                             }, saved: { project.savedAt = .now; library.save() })
    }

    private func heal(_ strokes: [HealStroke]) {
        guard let job = library.job(project, recipe: session.recipe) else { return }
        healing = true
        Task {
            defer { healing = false }
            guard let patch = await Self.repair(job, strokes) else { notice = Notice(text: "Nothing similar was found to fill this area", symbol: "exclamationmark.triangle"); return }
            session.source?.patches[patch.file] = CIImage(contentsOf: project.url(patch.file))
            session.change { $0.patches.append(patch) }
        }
    }

    @concurrent nonisolated private static func repair(_ job: PhotoJob, _ strokes: [HealStroke]) async -> HealPatch? {
        guard let source = await job.source(maxPixel: nil) else { return nil }
        var earlier = EditRecipe()
        earlier.patches = job.recipe.patches
        let photo = Renderer.render(source, earlier)
        guard let result = Heal.run(photo: photo, mask: mask(strokes, photo.extent.size)) else { return nil }
        let name = "patch-\(UUID().uuidString.prefix(8)).png"
        guard let out = CGImageDestinationCreateWithURL(Files.url(job.id, name) as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, result.image, nil)
        return CGImageDestinationFinalize(out) ? HealPatch(file: name, rect: result.rect) : nil
    }

    nonisolated static func mask(_ strokes: [HealStroke], _ size: CGSize) -> CIImage {
        let k = min(1, 1400 / max(size.width, size.height)), w = max(1, Int(size.width * k)), h = max(1, Int(size.height * k))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setStrokeColor(gray: 1, alpha: 1); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for s in strokes {
            let pts = s.points.map { CGPoint(x: $0.x * CGFloat(w), y: (1 - $0.y) * CGFloat(h)) }
            guard let first = pts.first else { continue }
            ctx.setLineWidth(s.width * CGFloat(min(w, h)))
            ctx.move(to: first); pts.forEach { ctx.addLine(to: $0) }; ctx.addLine(to: CGPoint(x: pts.last!.x + 0.1, y: pts.last!.y)); ctx.strokePath()
        }
        return CIImage(cgImage: ctx.makeImage()!, options: [.colorSpace: NSNull()]).soft(CGFloat(max(w, h)) / 500)
    }
}

/// Close, history and save, shared by every editor.
struct EditorBar<Menu: View>: View {
    /// Set when there is an original to compare with.
    var session: EditSession?
    let canUndo: Bool, canRedo: Bool
    let undo: () -> Void, redo: () -> Void
    let close: () -> Void
    let save: () -> Void
    @ViewBuilder var menu: Menu

    var body: some View {
        HStack(spacing: 2) {
            Button("Close", systemImage: "chevron.left", action: close).hitArea().accessibilityIdentifier("close")
            Spacer()
            Button("Undo", systemImage: "arrow.uturn.backward", action: undo).disabled(!canUndo).hitArea().accessibilityIdentifier("undo")
            Button("Redo", systemImage: "arrow.uturn.forward", action: redo).disabled(!canRedo).hitArea().accessibilityIdentifier("redo")
            if let session {
                Image(systemName: "square.split.2x1").foregroundStyle(session.recipe.isUntouched ? .secondary : .primary).hitArea()
                    .onLongPressGesture(minimumDuration: 60, perform: {}) { session.comparing = $0 }
                    .accessibilityElement().accessibilityLabel("Compare with the original").accessibilityAddTraits(.isButton)
                    .accessibilityAction { session.comparing.toggle() }
            }
            SwiftUI.Menu { menu } label: { Image(systemName: "ellipsis").hitArea() }.accessibilityLabel("More")
            Button("Save", action: save).buttonStyle(.plain).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 16).frame(height: 34).background(Color.accentColor, in: .rect(cornerRadius: 5)).padding(.leading, 6).accessibilityIdentifier("save")
        }
        .labelStyle(.iconOnly).tint(.primary).font(.system(size: 17)).padding(.horizontal, 12).frame(height: 50)
    }
}
