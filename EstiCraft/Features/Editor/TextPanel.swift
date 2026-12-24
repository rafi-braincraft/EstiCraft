import SwiftUI

/// Captions: nine small tools for the selected layer. Collages use the same controls.
struct TextPanel: View {
    @Bindable var session: EditSession

    var body: some View {
        if session.text != nil {
            TextControls(text: Binding { session.text ?? TextLayer() } set: { session.text = $0 }, depth: !session.isVideo, hasSubject: session.hasSubject, began: { session.checkpoint() },
                         copy: { if var t = session.text { t.id = UUID(); t.center.y = min(t.center.y + 0.08, 1); session.change { $0.texts.append(t) }; session.textID = t.id } },
                         delete: { let id = session.textID; session.textID = nil; session.change { $0.texts.removeAll { $0.id == id } } }, done: { session.textID = nil })
        } else {
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                if !session.recipe.texts.isEmpty { Text("Tap a caption on the photo to change it.").font(.footnote).foregroundStyle(.secondary) }
                Button("Add text", systemImage: "plus") {
                    let layer = TextLayer(center: CGPoint(x: 0.5, y: 0.5 + 0.1 * Double(session.recipe.texts.count % 4)))
                    session.change { $0.texts.append(layer) }; session.textID = layer.id
                }
                .buttonStyle(.quiet(wide: false)).accessibilityIdentifier("add-text")
                Spacer(minLength: 0)
            }
        }
    }
}

struct TextControls: View {
    enum Tool: String, CaseIterable, Identifiable {
        case type, font, color, align, spacing, opacity, box, outline, shadow
        var id: String { rawValue }
        var title: String { ["type": "Type", "font": "Font", "color": "Colour", "align": "Layout", "spacing": "Spacing", "opacity": "Opacity", "box": "Box", "outline": "Outline", "shadow": "Shadow"][rawValue]! }
        var icon: String {
            switch self {
            case .type: "keyboard"
            case .font: "textformat.alt"
            case .color: "paintpalette"
            case .align: "text.aligncenter"
            case .spacing: "arrow.left.and.right.text.vertical"
            case .opacity: "circle.lefthalf.filled"
            case .box: "a.square.fill"
            case .outline: "a.square"
            case .shadow: "shadow"
            }
        }
    }

    @Binding var text: TextLayer
    var depth = true
    var hasSubject = false
    var began: () -> Void
    var copy: () -> Void
    var delete: () -> Void
    var done: () -> Void
    @State private var tool = Tool.type
    @State private var fontGroup = Fonts.groups[0]
    @State private var slider = 0
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tool {
                case .type:
                    TextField("Your text", text: $text.text, axis: .vertical).lineLimit(1...3).font(.title3).multilineTextAlignment(.center).focused($typing).padding(12)
                        .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 6)).padding(.horizontal, 20).accessibilityIdentifier("caption-field")
                        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = false } } }
                case .font: fonts
                case .color: Swatches(color: optional(\.color), allowsNone: false, began: began)
                case .align: layout
                case .spacing: sliders([("Letters", \.tracking, -0.1, 0.6, 0), ("Lines", \.leading, -0.4, 1, 0)])
                case .opacity: Ruler(title: "Opacity", value: $text.opacity, range: 0.05...1, reset: 1, began: began)
                case .box: VStack(spacing: 0) { Swatches(color: $text.box, began: began); if text.box != nil { Ruler(title: "Corners", value: $text.boxCorner, reset: 0.25, began: began) } }
                case .outline: VStack(spacing: 0) { Swatches(color: $text.outline, began: began); if text.outline != nil { Ruler(title: "Width", value: $text.outlineWidth, reset: 0.3, began: began) } }
                case .shadow: VStack(spacing: 0) { Swatches(color: $text.shadow, began: began); if text.shadow != nil { sliders([("Opacity", \.shadowOpacity, 0, 1, 0.6), ("Blur", \.shadowBlur, 0, 1, 0.4), ("Distance", \.shadowDistance, 0, 1, 0.3)]) } }
                }
            }
            .frame(maxHeight: .infinity)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Tool.allCases) { t in
                        Button { tool = t; slider = 0 } label: {
                            VStack(spacing: 4) { Image(systemName: t.icon).font(.system(size: 16)).frame(height: 18); Text(t.title).font(.system(size: 10)) }
                                .foregroundStyle(tool == t ? Color.accentColor : .secondary).frame(minWidth: 54, minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("text-\(t.rawValue)").accessibilityAddTraits(tool == t ? .isSelected : [])
                    }
                    Divider().frame(height: 26).padding(.horizontal, 6)
                    Button("Duplicate", systemImage: "plus.square.on.square", action: copy).hitArea()
                    Button("Delete", systemImage: "trash", role: .destructive, action: delete).hitArea()
                    Button("Done", systemImage: "checkmark", action: done).hitArea().accessibilityIdentifier("text-done")
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden).frame(height: 48)
        }
    }

    private func optional(_ path: WritableKeyPath<TextLayer, String>) -> Binding<String?> { Binding { text[keyPath: path] } set: { if let v = $0 { text[keyPath: path] = v } } }

    private var fonts: some View {
        VStack(spacing: 4) {
            ChipRow(items: Fonts.groups.map { ($0, $0) }, selection: $fontGroup, spacing: 16).frame(height: 40)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(Fonts.all.filter { $0.group == fontGroup }) { f in
                        let on = text.font == f.id
                        Button { began(); text.font = f.id } label: {
                            VStack(spacing: 3) {
                                Text("Ag").font(Font(f.font(28))).frame(height: 46)
                                HStack(spacing: 4) { Text(f.title).font(.caption2).foregroundStyle(on ? Color.primary : .secondary); if f.pro { ProTag() } }
                            }
                            .padding(.horizontal, 12).frame(minWidth: 84, minHeight: 78).circled(on, seed: Double(f.title.count))
                        }
                        .buttonStyle(.plain).accessibilityLabel(f.pro ? "\(f.title), Pro" : f.title).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear { fontGroup = Fonts.style(text.font).group }
    }

    private var layout: some View {
        VStack(spacing: 12) {
            Picker("Alignment", selection: $text.align) {
                Image(systemName: "text.alignleft").accessibilityLabel("Left").tag(TextLayer.Align.left)
                Image(systemName: "text.aligncenter").accessibilityLabel("Centre").tag(TextLayer.Align.center)
                Image(systemName: "text.alignright").accessibilityLabel("Right").tag(TextLayer.Align.right)
            }
            .pickerStyle(.segmented)
            if depth {
                Toggle("Behind the subject", isOn: Binding { text.behindSubject } set: { began(); text.behindSubject = $0 }).disabled(!hasSubject).tint(.accentColor)
                if !hasSubject { Text("Needs a photo with a clear subject.").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .font(.subheadline).padding(.horizontal, 24)
    }

    private func sliders(_ items: [(String, WritableKeyPath<TextLayer, Double>, Double, Double, Double)]) -> some View {
        let i = min(slider, items.count - 1), s = items[i]
        return VStack(spacing: 0) {
            ChipRow(items: items.indices.map { ($0, items[$0].0) }, selection: Binding { i } set: { slider = $0 }, spacing: 16).frame(height: 36)
            Ruler(title: s.0, value: Binding { text[keyPath: s.1] } set: { text[keyPath: s.1] = $0 }, range: s.2...s.3, reset: s.4, began: began).id(i)
        }
    }
}

/// Colours that work on photos, plus the system picker for everything else.
struct Swatches: View {
    static let all = ["#FFFFFF", "#F4EFE6", "#D9D4CB", "#8B8B8E", "#1A1A1A", "#000000", "#FF4B2B", "#D3566C", "#F1C4CB", "#F2B134", "#F6E27A", "#B8593A", "#6F7440", "#2F8F7B", "#9CC3DD", "#2E7DA6", "#1D2A5C", "#7A63A8", "#C9B6E0"]
    @Binding var color: String?
    var allowsNone = true
    var began: () -> Void = {}

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                if allowsNone {
                    Button { began(); color = nil } label: { Image(systemName: "circle.slash").font(.title2).foregroundStyle(color == nil ? Color.accentColor : .secondary).hitArea() }.buttonStyle(.plain).accessibilityLabel("None")
                }
                ColorPicker("Custom colour", selection: Binding { Color(hex: color ?? "#FFFFFF") } set: { began(); color = $0.hex }, supportsOpacity: false).labelsHidden().hitArea()
                ForEach(Self.all, id: \.self) { c in
                    Button { began(); color = c } label: {
                        Circle().fill(Color(hex: c)).overlay { Circle().strokeBorder(Theme.line) }.frame(width: 30, height: 30).padding(4).circled(color == c, seed: 1).hitArea()
                    }
                    .buttonStyle(.plain).accessibilityLabel("Colour \(c)").accessibilityAddTraits(color == c ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden).frame(height: 56)
    }
}
