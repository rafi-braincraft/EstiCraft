import SwiftUI

struct AddPanel: View {
    let empty: Int
    let fill: () -> Void
    let photo: () -> Void
    let text: () -> Void
    let sticker: (Sticker) -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                if empty > 0 { Button("Add \(empty) photo\(empty == 1 ? "" : "s")", systemImage: "photo.on.rectangle", action: fill).buttonStyle(.primary).accessibilityIdentifier("fill-slots") }
                else { Button("Photo", systemImage: "photo", action: photo).buttonStyle(.quiet).accessibilityIdentifier("add-photo") }
                Button("Text", systemImage: "textformat", action: text).buttonStyle(.quiet(wide: empty == 0)).accessibilityIdentifier("add-text")
            }
            .padding(.horizontal, 18)
            ScrollView(.horizontal) {
                LazyHGrid(rows: [GridItem(.fixed(48)), GridItem(.fixed(48))], spacing: 10) {
                    ForEach(Sticker.all) { s in
                        Button { sticker(s) } label: { StickerView(name: s.id, color: s.color == "#1A1A1A" ? "#F3F3F1" : nil).aspectRatio(s.ratio, contentMode: .fit).padding(4).frame(width: s.ratio > 2.5 ? 84 : 52, height: 48).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel("\(s.title) sticker").accessibilityIdentifier("sticker-\(s.id)")
                    }
                }
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 10)
    }
}

struct BackgroundPanel: View {
    @Binding var fill: CanvasFill
    let began: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            ChipRow(items: CanvasBackdrop.patterns.map { ($0, $0) }, selection: Binding { fill.pattern.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Plain" } set: { began(); fill.pattern = $0 == "Plain" ? nil : $0.lowercased() }).frame(height: 44)
            Swatches(color: Binding { fill.color } set: { if let c = $0 { fill.color = c } }, allowsNone: false, began: began)
            if fill.pattern != nil && fill.pattern != "paper" {
                Text("Pattern colour").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                Swatches(color: $fill.color2, began: began)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }
}

struct SlidesPanel: View {
    let doc: CanvasDocument
    let pictures: [UUID: UIImage]
    let current: Int
    let go: (Int) -> Void
    let change: ((inout CanvasDocument) -> Void) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(0..<doc.slides, id: \.self) { i in
                        let size = CGSize(width: 92 * doc.ratio, height: 92)
                        Button { go(i) } label: {
                            VStack(spacing: 6) {
                                CanvasArt(document: doc, slide: size, page: i, pictures: pictures).circled(i == current, seed: Double(i))
                                Text("\(i + 1)").font(Theme.mark).foregroundStyle(i == current ? Color.primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain).accessibilityLabel("Slide \(i + 1)").accessibilityAddTraits(i == current ? .isSelected : [])
                    }
                    Button { change { $0.addSlide() }; go(doc.slides) } label: { RoundedRectangle(cornerRadius: 3).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary).frame(width: 60, height: 92).overlay { Image(systemName: "plus") }.contentShape(.rect) }
                        .buttonStyle(.plain).disabled(doc.slides >= CanvasDocument.maxSlides).accessibilityLabel("Add slide").accessibilityIdentifier("add-slide").padding(.bottom, 20)
                }
                .padding(.horizontal, 22).padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            HStack {
                Button("Move left", systemImage: "arrow.left") { change { $0.moveSlide(current, to: current - 1) }; go(current - 1) }.disabled(current == 0)
                Spacer()
                Button("Delete slide", systemImage: "trash", role: .destructive) { change { $0.removeSlide(current) } }.disabled(doc.slides == 1).labelStyle(.titleAndIcon)
                Spacer()
                Button("Move right", systemImage: "arrow.right") { change { $0.moveSlide(current, to: current + 1) }; go(current + 1) }.disabled(current >= doc.slides - 1)
            }
            .labelStyle(.iconOnly).font(.subheadline).buttonStyle(.borderless).padding(.horizontal, 26).frame(height: 44)
        }
    }
}

struct ShapePanel: View {
    static let all: [(String, Double)] = [("4:5", 0.8), ("3:4", 0.75), ("1:1", 1), ("9:16", 9 / 16), ("5:4", 1.25), ("4:3", 4 / 3), ("16:9", 16 / 9)]
    let ratio: Double
    let pick: (Double) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 18) {
                ForEach(Self.all, id: \.0) { name, r in
                    let on = abs(ratio - r) < 0.01
                    Button { pick(r) } label: {
                        VStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 3).strokeBorder(on ? Color.primary : .secondary, lineWidth: 1.5).frame(width: r < 1 ? 58 * r : 58, height: r < 1 ? 58 : 58 / r).frame(height: 62, alignment: .bottom).padding(6).circled(on, seed: r)
                            Text(name).font(.caption).foregroundStyle(on ? Color.primary : .secondary)
                        }
                        .frame(minWidth: 52).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 24)
        }
        .scrollIndicators(.hidden)
    }
}

/// Buttons every selected element has.
private struct ElementBar: View {
    let order: (Bool) -> Void
    let copy: () -> Void
    let delete: () -> Void
    let done: () -> Void

    var body: some View {
        HStack {
            Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { order(true) }.hitArea()
            Button("Send to back", systemImage: "square.3.layers.3d.bottom.filled") { order(false) }.hitArea()
            Spacer()
            Button("Duplicate", systemImage: "plus.square.on.square", action: copy).hitArea()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete).hitArea().accessibilityIdentifier("element-delete")
            Button("Done", systemImage: "checkmark", action: done).hitArea().accessibilityIdentifier("element-done")
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 48)
    }
}

struct StickerControls: View {
    @Binding var element: CanvasElement
    let began: () -> Void
    let order: (Bool) -> Void
    let copy: () -> Void
    let delete: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Swatches(color: Binding { element.color ?? Sticker.named(element.sticker ?? "").color } set: { element.color = $0 }, allowsNone: false, began: began)
            Ruler(title: "Turn", value: Binding { element.rotation / 180 } set: { element.rotation = $0 * 180 }, range: -1...1, began: began)
            ElementBar(order: order, copy: copy, delete: delete, done: done)
        }
    }
}

struct FrameControls: View {
    enum Tool: String, CaseIterable { case photo = "Photo", shape = "Shape", border = "Border", turn = "Turn" }
    @Binding var element: CanvasElement
    @Binding var positioning: Bool
    let noSubject: Bool
    let began: () -> Void
    let replace: () -> Void
    let edit: () -> Void
    let order: (Bool) -> Void
    let copy: () -> Void
    let delete: () -> Void
    let done: () -> Void
    @State private var tool = Tool.photo

    var body: some View {
        VStack(spacing: 4) {
            ChipRow(items: Tool.allCases.map { ($0, $0.rawValue) }, selection: $tool).frame(height: 42)
            Group {
                switch tool {
                case .photo:
                    VStack(spacing: 8) {
                        HStack(spacing: 0) {
                            action("Edit", "slider.horizontal.3", action: edit).accessibilityIdentifier("photo-edit")
                            action("Replace", "arrow.triangle.2.circlepath", action: replace)
                            action("Position", "arrow.up.and.down.and.arrow.left.and.right", on: positioning) { positioning.toggle() }.disabled(element.photo.cutout)
                            action("Cut out", "scissors", on: element.photo.cutout) { began(); element.photo.cutout.toggle(); positioning = false }.accessibilityIdentifier("photo-cutout")
                            action("Shadow", "square.filled.on.square", on: element.shadow) { began(); element.shadow.toggle() }
                        }
                        Text(positioning ? "Drag to move the photo, pinch to zoom." : element.photo.cutout && noSubject ? "No clear subject was found, so the whole photo is shown." : " ").font(.caption).foregroundStyle(.secondary)
                    }
                case .shape:
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(FrameShape.all, id: \.0) { id, title in
                                let on = element.shape == id
                                Button { began(); element.shape = id } label: { VStack(spacing: 6) { FrameShape(name: id).fill(on ? Color.primary : .secondary).frame(width: 44, height: 50).padding(4).circled(on, seed: Double(id.count)); Text(title).font(.caption2) } }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                case .border:
                    VStack(spacing: 0) {
                        Ruler(title: "Width", value: Binding { element.border * 10 } set: { element.border = $0 / 10; if element.border == 0 { element.lip = 0 } }, began: began)
                        if element.border > 0 { Swatches(color: Binding { element.color ?? "#FFFFFF" } set: { element.color = $0 }, allowsNone: false, began: began) }
                    }
                case .turn: Ruler(title: "Turn", value: Binding { element.rotation / 45 } set: { element.rotation = $0 * 45 }, range: -1...1, began: began)
                }
            }
            .frame(maxHeight: .infinity)
            ElementBar(order: order, copy: copy, delete: delete, done: done)
        }
    }

    private func action(_ title: String, _ icon: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(spacing: 6) { Image(systemName: icon).font(.system(size: 19)).frame(height: 24); Text(title).font(.caption2) }.foregroundStyle(on ? Color.accentColor : .primary).frame(maxWidth: .infinity, minHeight: 52).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
