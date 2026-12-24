import SwiftData
import SwiftUI

/// Controls for the current section. Used by the photo editor, the clip editor and collages.
struct RecipePanel: View {
    @Bindable var session: EditSession

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch session.section {
                case .looks: LookPanel(session: session, kind: .look).id("looks")
                case .cameras: LookPanel(session: session, kind: .camera).id("cameras")
                case .light: LookPanel(session: session, kind: .scene).id("light")
                case .effects, .adjust, .retouch: ToolPanel(session: session, group: session.section.rawValue)
                case .text: TextPanel(session: session)
                case .crop: CropPanel(session: session)
                case .heal: HealPanel(session: session)
                }
            }
            .frame(height: 220, alignment: .bottom)
            SectionBar(session: session)
        }
        .background(Theme.ink)
    }
}

struct SectionBar: View {
    @Bindable var session: EditSession

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(session.sections) { s in
                        Button { session.section = s; session.tool = nil } label: {
                            VStack(spacing: 4) {
                                Image(systemName: s.icon).font(.system(size: 18)).frame(height: 22)
                                Text(s.title).font(.caption2)
                            }
                            .foregroundStyle(session.section == s ? Color.accentColor : .secondary).frame(minWidth: 62, minHeight: 50).contentShape(.rect)
                        }
                        .buttonStyle(.plain).id(s).accessibilityIdentifier("section-\(s.rawValue)").accessibilityAddTraits(session.section == s ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)
            .onChange(of: session.section) { _, s in withAnimation(.snappy) { scroll.scrollTo(s, anchor: .center) } }
        }
        .frame(height: 54).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }
}

// MARK: - Looks, cameras and scenes

struct LookPanel: View {
    enum Kind { case look, camera, scene }
    @Bindable var session: EditSession
    let kind: Kind
    @Environment(Prefs.self) private var prefs
    @Environment(Library.self) private var library
    @Query(sort: \Preset.order) private var presets: [Preset]
    @State private var group = "All"
    @State private var part = "filter"
    @State private var naming = false
    @State private var presetName = ""
    @State private var renaming: Preset?

    private struct Entry: Identifiable { var id: String; var title: String; var pro: Bool }

    private var path: WritableKeyPath<EditRecipe, LookUse?> { switch kind { case .look: \.look; case .camera: \.camera; case .scene: \.scene } }
    private var use: LookUse? { session.recipe[keyPath: path] }

    private var groups: [String] {
        guard kind == .look else { return [] }
        return ["All"] + ContentPack.shared.looks.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } } + ["Mine"]
    }

    private var entries: [Entry] {
        switch kind {
        case .scene: ContentPack.shared.scenes.map { Entry(id: $0.id, title: $0.title, pro: $0.pro == true) }
        default:
            prefs.ranked(kind == .look ? ContentPack.shared.looks : ContentPack.shared.cameras).filter { group == "All" || $0.group == group }.map { Entry(id: $0.id, title: $0.title, pro: $0.pro == true) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let use, group != "Mine" { strength(use) } else { Spacer(minLength: 0) }
            if kind == .scene && !session.searching && !session.hasSubject {
                Text("No clear subject was found, so the whole photo is lit.").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
            }
            if !groups.isEmpty { ChipRow(items: groups.map { ($0, $0) }, selection: $group).frame(height: 40) }
            if group == "Mine" { mine } else { strip }
        }
        .alert(renaming == nil ? "Save as preset" : "Rename preset", isPresented: $naming) {
            TextField("Name", text: $presetName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                let name = presetName.trimmingCharacters(in: .whitespaces)
                if let renaming { renaming.name = name.isEmpty ? renaming.name : name; library.save() }
                else { library.addPreset(name.isEmpty ? "Preset \(presets.count + 1)" : name, color: PresetCell.colors[presets.count % PresetCell.colors.count], recipe: session.recipe) }
                renaming = nil
            }
        } message: { if renaming == nil { Text("Keeps the look and every slider. Crop, text and healing stay with this photo.") } }
    }

    private func strength(_ use: LookUse) -> some View {
        let look = ContentPack.shared.look(use.id), parts = kind == .camera ? look?.parts ?? [] : []
        let id = kind == .scene ? "amount" : kind == .camera && parts.contains { $0.id == part } ? part : "filter"
        let base = parts.first { $0.id == id }?.amount ?? 1
        return VStack(spacing: 0) {
            if kind == .camera { ChipRow(items: parts.filter { $0.id != "date" }.map { ($0.id, $0.title) }, selection: Binding { id } set: { part = $0 }, spacing: 16).frame(height: 32) }
            Ruler(title: kind == .camera ? "Strength" : look?.title ?? ContentPack.shared.scene(use.id)?.title ?? "Strength",
                  value: Binding { self.use?.amounts[id] ?? base } set: { session.recipe[keyPath: path]?.amounts[id] = $0 }, reset: base) { session.checkpoint() }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                LookCell(session: session, key: "none", title: "None", pro: false, selected: use == nil, recipe: EditRecipe()) { session.change { $0[keyPath: path] = nil } }
                ForEach(entries) { e in
                    LookCell(session: session, key: "\(kind)-\(e.id)", title: e.title, pro: e.pro, selected: use?.id == e.id, recipe: sample(e.id)) {
                        guard use?.id != e.id else { return }
                        session.change { $0[keyPath: path] = LookUse(id: e.id) }; part = "filter"
                    }
                }
            }
            .padding(.horizontal, 18)
        }
        .scrollIndicators(.hidden).frame(height: 104)
    }

    private func sample(_ id: String) -> EditRecipe {
        var r = EditRecipe()
        r[keyPath: path] = LookUse(id: id)
        return r
    }

    private var mine: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                Button { presetName = ""; renaming = nil; naming = true } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary).frame(width: 66, height: 78).overlay { Image(systemName: "plus") }
                        Text("Save edit").font(.caption2)
                    }
                }
                .buttonStyle(.plain).disabled(session.recipe.transferable.isUntouched).opacity(session.recipe.transferable.isUntouched ? 0.45 : 1)
                ForEach(presets) { p in
                    PresetCell(session: session, preset: p) { session.change { $0.paste(p.recipe) } }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { presetName = p.name; renaming = p; naming = true }
                            Menu("Colour", systemImage: "paintpalette") { ForEach(Array(zip(PresetCell.colors, PresetCell.names)), id: \.0) { c, n in Button(n) { p.color = c; library.save() } } }
                            Button("Move to front", systemImage: "arrow.left.to.line") { p.order = (presets.first?.order ?? 0) - 1; library.save() }
                            Button("Delete", systemImage: "trash", role: .destructive) { library.context.delete(p); library.save() }
                        }
                }
                if presets.isEmpty { Text("Save an edit you like and use it on any photo.").font(.footnote).foregroundStyle(.secondary).frame(width: 170, alignment: .leading) }
            }
            .padding(.horizontal, 18)
        }
        .scrollIndicators(.hidden).frame(height: 104)
    }
}

struct LookCell: View {
    let session: EditSession
    let key: String
    let title: String
    let pro: Bool
    let selected: Bool
    let recipe: EditRecipe
    var size = CGSize(width: 66, height: 78)
    let action: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Group { if let image { Filled(image: image) } else { Theme.panel } }.frame(width: size.width, height: size.height)
                    .overlay(alignment: .topTrailing) { if pro { ProTag().padding(3) } }.circled(selected, seed: Double(title.count))
                Text(title).font(.caption2).foregroundStyle(selected ? Color.primary : .secondary).lineLimit(1).frame(width: size.width + 6)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain).accessibilityLabel(pro ? "\(title), Pro" : title).accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("cell-\(key)")
        .task(id: session.thumbVersion) { image = await session.thumb(key, recipe) }
    }
}

struct PresetCell: View {
    static let colors = ["#FF4B2B", "#F2B134", "#2F8F7B", "#2E7DA6", "#7A63A8", "#D3566C"]
    static let names = ["Vermilion", "Yellow", "Green", "Blue", "Violet", "Pink"]
    let session: EditSession
    let preset: Preset
    let action: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Group { if let image { Filled(image: image) } else { Theme.panel } }.frame(width: 66, height: 78)
                    .overlay(alignment: .bottom) { Color(hex: preset.color).frame(height: 5) }
                Text(preset.name).font(.caption2).lineLimit(1).frame(width: 72)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .task(id: session.thumbVersion) { image = await session.thumb("preset-\(preset.id)", preset.recipe) }
    }
}

// MARK: - Tools

struct ToolPanel: View {
    @Bindable var session: EditSession
    let group: String

    private var tools: [ToolSpec] {
        (ContentPack.shared.groups.first { $0.id == group }?.tools ?? []).filter { !session.isVideo || $0.photoOnly != true }
    }

    var body: some View {
        if let tool = session.tool { ToolDetail(session: session, tool: tool) } else {
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if group == "retouch" && !session.searching && !session.hasFace {
                    Text("No face was found in this photo.").font(.footnote).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(tools) { t in
                            Button { session.tool = t } label: {
                                VStack(spacing: 7) {
                                    Image(systemName: t.icon).font(.system(size: 21)).frame(width: 48, height: 40)
                                        .overlay(alignment: .topTrailing) { if t.pro == true { ProTag().offset(x: 13, y: -7) } }
                                    Text(t.title).font(.caption2).lineLimit(1)
                                    Circle().fill(session.recipe.isActive(t) ? Color.accentColor : .clear).frame(width: 5, height: 5)
                                }
                                .padding(.top, 10).frame(minWidth: 70).contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("tool-\(t.id)").accessibilityValue(session.recipe.isActive(t) ? "In use" : "")
                            .disabled(t.needs == "face" && !session.hasFace).opacity(t.needs == "face" && !session.hasFace ? 0.4 : 1)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.hidden)
                Spacer(minLength: 0)
            }
        }
    }
}

struct ToolDetail: View {
    @Bindable var session: EditSession
    let tool: ToolSpec
    @State private var controlID: String?

    private var control: ControlSpec? { tool.controls.first { $0.id == controlID } ?? tool.controls.first }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if tool.needs == "subject" && !session.searching && !session.hasSubject {
                Text("No clear subject was found. Results will be weaker.").font(.caption).foregroundStyle(.secondary)
            }
            if let options = tool.options { strip(options) }
            if tool.controls.count > 1 {
                ChipRow(items: tool.controls.map { ($0.id, $0.title) }, selection: Binding { control?.id ?? "" } set: { controlID = $0 }, spacing: 16).frame(height: 38)
            }
            if let c = control {
                let off = tool.options != nil && tool.mixed != true && session.recipe.choices[tool.id] == nil
                Ruler(title: c.title, value: session.value(c.id), range: c.min...c.max, reset: c.def) { session.checkpoint() }.disabled(off).opacity(off ? 0.35 : 1).id(c.id)
            }
            HStack {
                Button("Reset") { session.change { $0.reset(tool) } }.disabled(!session.recipe.isActive(tool)).hitArea()
                Spacer()
                HStack(spacing: 6) { Text(tool.title).fontWeight(.semibold); if tool.pro == true { ProTag() } }
                Spacer()
                Button("Done") { session.tool = nil }.fontWeight(.semibold).tint(.accentColor).hitArea().accessibilityIdentifier("tool-done")
            }
            .font(.subheadline).buttonStyle(.borderless).padding(.horizontal, 20).frame(height: 42)
        }
    }

    private func strip(_ options: [OptionSpec]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                Button { session.change { $0.choices[tool.id] = nil } } label: {
                    Image(systemName: "circle.slash").font(.title3).foregroundStyle(.secondary).frame(width: 48, height: 64).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("None")
                ForEach(options) { o in
                    let on = session.recipe.choices[tool.id] == o.id
                    if let color = o.color {
                        Button { pick(o) } label: {
                            VStack(spacing: 6) {
                                Circle().fill(Color(hex: color)).frame(width: 38, height: 38).padding(4).circled(on, seed: Double(o.title.count))
                                    .overlay(alignment: .topTrailing) { if o.pro == true { ProTag().offset(x: 10, y: -4) } }
                                Text(o.title).font(.caption2).foregroundStyle(on ? Color.primary : .secondary)
                            }
                            .frame(minWidth: 58)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("option-\(o.id)").accessibilityAddTraits(on ? .isSelected : [])
                    } else {
                        LookCell(session: session, key: "\(tool.id)-\(o.id)", title: o.title, pro: o.pro == true && tool.pro != true, selected: on, recipe: sample(o.id), size: CGSize(width: 54, height: 58)) { pick(o) }
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden).frame(height: 88)
    }

    private func sample(_ option: String) -> EditRecipe { var r = EditRecipe(); r.choices[tool.id] = option; return r }
    private func pick(_ o: OptionSpec) { session.change { $0.choices[tool.id] = o.id } }
}

// MARK: - Crop and heal

struct CropPanel: View {
    @Bindable var session: EditSession
    private static let shapes: [(String, CGFloat?)] = [("Free", nil), ("Original", 0), ("1:1", 1), ("4:5", 0.8), ("3:4", 0.75), ("2:3", 2 / 3), ("9:16", 9 / 16), ("5:4", 1.25), ("4:3", 4 / 3), ("3:2", 1.5), ("16:9", 16 / 9)]

    var body: some View {
        VStack(spacing: 4) {
            Ruler(title: "Straighten", value: Binding { session.recipe.crop.straighten / 45 } set: { session.recipe.crop.straighten = $0 * 45 }, range: -1...1) { session.checkpoint() }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Self.shapes, id: \.0) { name, shape in
                        let on = session.cropShape == shape
                        Button { pick(shape) } label: {
                            Text(name).font(.footnote.weight(on ? .bold : .regular)).padding(.horizontal, 12).frame(minHeight: 34).background(Color.primary.opacity(on ? 0.2 : 0.07), in: .rect(cornerRadius: 4)).frame(minHeight: 44)
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
            HStack {
                Button("Turn", systemImage: "rotate.right") { turn() }
                Spacer()
                Button("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { session.change { $0.crop.flipH.toggle(); $0.crop.rect.origin.x = 1 - $0.crop.rect.maxX } }
                Spacer()
                Button("Flip vertically", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down") { session.change { $0.crop.flipV.toggle(); $0.crop.rect.origin.y = 1 - $0.crop.rect.maxY } }
                Spacer()
                Button("Reset") { session.cropShape = nil; session.change { $0.crop = CropState() } }.labelStyle(.titleOnly).disabled(session.recipe.crop.isIdentity)
            }
            .labelStyle(.iconOnly).font(.title3).buttonStyle(.borderless).tint(.primary).padding(.horizontal, 26).frame(height: 44)
        }
    }

    private func pick(_ shape: CGFloat?) {
        session.cropShape = shape
        guard let ratio = session.cropRatio, let source = session.source else { return }
        session.change { $0.crop.rect = CropState.centered(ratio: ratio, in: $0.crop.frameSize(source.image.extent.size)) }
    }

    /// A clockwise quarter turn carries the crop with it.
    private func turn() {
        session.change { r in
            let c = r.crop.rect
            r.crop.turns = (r.crop.turns + 1) % 4
            r.crop.rect = CGRect(x: 1 - c.maxY, y: c.minX, width: c.height, height: c.width)
        }
        if let s = session.cropShape, s != 0 { session.cropShape = nil }
    }
}

struct HealPanel: View {
    @Bindable var session: EditSession
    @AppStorage("brush") private var brush = 0.3

    static func width(_ brush: Double) -> Double { 0.02 + brush * 0.20 }

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Text("Brush over a spot, a wire or a stranger to remove it.").font(.footnote).foregroundStyle(.secondary)
            Ruler(title: "Brush size", value: $brush, reset: 0.3)
            Button("Remove last repair") { session.change { _ = $0.patches.popLast() } }.font(.subheadline).buttonStyle(.borderless).disabled(session.recipe.patches.isEmpty).hitArea()
        }
        .padding(.bottom, 6)
    }
}
