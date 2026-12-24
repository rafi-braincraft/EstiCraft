import SwiftData
import SwiftUI

/// Everything the person has made, laid out like a contact sheet. Choosing a frame circles it.
struct StudioView: View {
    enum Filter: String, CaseIterable { case all = "All", photos = "Photos", videos = "Videos", collages = "Collages", edited = "Edited", unsaved = "Not saved" }

    @Binding var selecting: Bool
    let open: (Project) -> Void
    let create: (Creation) -> Void
    let sample: () -> Void
    @Environment(Library.self) private var library
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]
    @State private var filter = Filter.all
    @State private var chosen: Set<UUID> = []
    @State private var settings = false
    @State private var saving: SaveRequest?
    @State private var deleting = false
    @State private var notice: Notice?

    private var shown: [Project] {
        projects.filter { p in
            switch filter {
            case .all: true
            case .photos: p.kind == .photo
            case .videos: p.kind == .montage
            case .collages: p.kind == .canvas
            case .edited: p.isEdited
            case .unsaved: p.isEdited && p.savedAt == nil
            }
        }
    }
    private var picked: [Project] { projects.filter { chosen.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(selecting ? "\(chosen.count) chosen" : "Studio").font(Theme.display(.title)).contentTransition(.numericText())
                Spacer()
                if !projects.isEmpty { Button(selecting ? "Done" : "Select") { withAnimation(.snappy) { selecting.toggle(); chosen = [] } }.font(.subheadline.weight(.semibold)).hitArea().accessibilityIdentifier("select") }
                if !selecting { Button("Settings", systemImage: "gearshape") { settings = true }.labelStyle(.iconOnly).font(.title3).hitArea().accessibilityIdentifier("settings") }
            }
            .tint(.primary).padding(.horizontal, 18).frame(height: 56)
            if projects.isEmpty { empty } else { sheet }
        }
        .background(Theme.paper).notice($notice)
        .safeAreaInset(edge: .bottom, spacing: 0) { if selecting { actions } }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(item: $saving) { SaveSheet(request: $0) }
        .confirmationDialog("Delete \(chosen.count == 1 ? "this project" : "\(chosen.count) projects")?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { withAnimation { library.delete(picked); leave() } }
        } message: { Text("The edits are removed from EstiCraft. Photos in your library are not touched.") }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            ContactStrip().frame(height: 170).padding(.horizontal, -24)
            Text("A blank sheet").font(Theme.display(.title2)).padding(.top, 12)
            Text("Bring in one photo or a whole roll. Originals are never changed.").foregroundStyle(.secondary)
            Button("Add photos") { create(.photos()) }.buttonStyle(.primary).accessibilityIdentifier("add-photos")
            Button("Try a sample photo", action: sample).buttonStyle(.quiet).accessibilityIdentifier("sample")
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var sheet: some View {
        ScrollView {
            ChipRow(items: Filter.allCases.map { ($0, $0.rawValue) }, selection: $filter).frame(height: 44)
            if shown.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary).padding(.top, 60) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                ForEach(shown) { p in frame(p, number: projects.count - (projects.firstIndex(of: p) ?? 0)) }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
    }

    private func frame(_ p: Project, number: Int) -> some View {
        let on = chosen.contains(p.id)
        return Button {
            if selecting { if on { chosen.remove(p.id) } else { chosen.insert(p.id) } } else { open(p) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Group { if let image = library.thumb(p) { Filled(image: image) } else { Theme.line.overlay { Image(systemName: p.kind == .montage ? "film.stack" : "rectangle.3.group").foregroundStyle(.secondary) } } }
                    .aspectRatio(0.8, contentMode: .fit).circled(on, seed: Double(number), width: 3.5)
                HStack(spacing: 4) {
                    Text("\(number)")
                    if p.isEdited { Circle().fill(p.savedAt == nil ? Color.accentColor : .secondary).frame(width: 5, height: 5) }
                    Spacer(minLength: 0)
                    if p.kind == .montage { Image(systemName: "play.fill").font(.system(size: 7)); Text(Duration.seconds(p.duration).formatted(.time(pattern: .minuteSecond))) }
                    if p.kind == .canvas { Image(systemName: "rectangle.3.group").font(.system(size: 9)) }
                }
                .font(Theme.mark).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).zIndex(on ? 1 : 0)
        .accessibilityLabel(label(p, number)).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("frame-\(number)")
        .contextMenu {
            if p.kind == .photo {
                Button("Copy edits", systemImage: "doc.on.doc") { copy(p) }.disabled(p.recipe.transferable.isUntouched)
                Button("Paste edits", systemImage: "doc.on.clipboard") { paste([p]) }.disabled(library.clipboard == nil)
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(p) }
            Button("Delete", systemImage: "trash", role: .destructive) { chosen = [p.id]; deleting = true }
        }
    }

    private func label(_ p: Project, _ number: Int) -> String {
        let kind = switch p.kind { case .photo: "Photo"; case .montage: "Video"; case .canvas: "Collage" }
        return "\(kind) \(number)" + (p.isEdited ? p.savedAt == nil ? ", edited, not saved" : ", saved" : "")
    }

    // MARK: Many at once

    private var actions: some View {
        let photos = picked.filter { $0.kind == .photo }
        return HStack {
            action("Copy edits", "doc.on.doc", chosen.count == 1 && photos.first.map { !$0.recipe.transferable.isUntouched } == true) { copy(photos[0]) }
            action("Paste edits", "doc.on.clipboard", !photos.isEmpty && library.clipboard != nil) { paste(photos) }
            action("Save", "square.and.arrow.down", !chosen.isEmpty) { save() }
            action("Duplicate", "plus.square.on.square", !chosen.isEmpty) { picked.forEach(library.duplicate); leave() }
            action("Delete", "trash", !chosen.isEmpty) { deleting = true }
        }
        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4).background(Theme.paper).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }

    private func action(_ title: String, _ icon: String, _ enabled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 18)).frame(height: 24); Text(title).font(.caption2) }.frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect) }
            .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityIdentifier("do-\(title.lowercased().replacing(" ", with: "-"))")
    }

    private func leave() { withAnimation(.snappy) { selecting = false; chosen = [] } }

    private func copy(_ p: Project) { library.clipboard = p.recipe.transferable; notice = Notice(text: "Edits copied. Choose photos to paste onto."); chosen = [] }

    private func paste(_ onto: [Project]) {
        Task { await library.paste(onto: onto); notice = Notice(text: onto.count == 1 ? "Edits pasted" : "Edits pasted onto \(onto.count) photos"); leave() }
    }

    private func save() {
        let ready = picked.filter { $0.kind != .montage }
        guard !ready.isEmpty else { notice = Notice(text: "Open a video to save it", symbol: "film.stack"); return }
        if ready.count < picked.count { notice = Notice(text: "Videos are saved from their own editor", symbol: "film.stack") }
        let library = library
        let items = ready.flatMap { p in p.kind == .photo ? p.recipe.proItems() : p.decode(CanvasDocument.self)?.proItems() ?? [] }
        saving = SaveRequest(kind: ready.contains { $0.kind == .photo } ? .photo : .pages, count: ready.count, proItems: items.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, removePro: {
            for p in ready {
                if p.kind == .photo { var r = p.recipe; r.removeProItems(); library.update(p, r, edited: !r.isUntouched); Task { await library.drawThumb(p) } }
                else if var d = p.decode(CanvasDocument.self) { d.removeProItems(); library.update(p, d) }
            }
        }, make: { options, progress in
            var files: [URL] = []
            for (i, p) in ready.enumerated() {
                try Task.checkCancellation()
                if let job = library.job(p) { files.append(try await PhotoExport.file(job, format: options.format, maxSide: options.maxSide)) }
                else if let d = p.decode(CanvasDocument.self) { files += try await CanvasExport.files(d, project: p.id, format: options.format, progress: SaveProgress()) }
                progress.value = Double(i + 1) / Double(ready.count)
            }
            return files
        }, saved: { ready.forEach { $0.savedAt = .now }; library.save(); leave() })
    }
}
