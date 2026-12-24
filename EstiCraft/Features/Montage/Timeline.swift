import SwiftUI

/// Clips on a strip that slides under a fixed needle. Clips that play together are shown side by side.
struct Timeline: View {
    let doc: MontageDocument
    let time: Double
    let selected: UUID?
    let frames: ClipFrames
    let seek: (Double) -> Void
    let select: (UUID?) -> Void
    /// Clip, seconds moved in the source, and whether the left edge was dragged.
    let trim: (UUID, Double, Bool, Bool) -> Void
    @State private var scrub = Grip<Double>()
    @State private var trimming = Grip<Bool>()

    static let scale = 46.0, height = 56.0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.clear.contentShape(.rect).onTapGesture { select(nil) }
                HStack(spacing: 0) { ForEach(doc.clips) { cell($0, tile: tile(geo.size.width)) } }
                    .offset(x: doc.layout == .sequence ? geo.size.width / 2 - time * Self.scale : (geo.size.width - CGFloat(doc.clips.count) * (tile(geo.size.width) + 1)) / 2)
                if doc.layout == .sequence {
                    Rectangle().fill(.white).frame(width: 2, height: Self.height + 16).shadow(radius: 2).position(x: geo.size.width / 2, y: geo.size.height / 2).allowsHitTesting(false)
                } else {
                    let k = doc.duration > 0 ? time / doc.duration : 0
                    Capsule().fill(Theme.line).frame(height: 3).overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: max((geo.size.width - 40) * k, 3)) }.padding(.horizontal, 20).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(height: geo.size.height).clipped()
            .gesture(DragGesture(minimumDistance: 4).onChanged { g in
                seek(scrub.hold(time, g.startLocation) + (doc.layout == .sequence ? -g.translation.width / Self.scale : g.translation.width / max(geo.size.width - 40, 1) * doc.duration))
            }.onEnded { _ in scrub.release() })
        }
        .frame(height: Self.height + 20)
        .accessibilityElement(children: .contain).accessibilityLabel("Timeline")
        .accessibilityValue("\(time.formatted(.number.precision(.fractionLength(1)))) of \(doc.duration.formatted(.number.precision(.fractionLength(1)))) seconds")
        .accessibilityAdjustableAction { seek(time + ($0 == .increment ? 0.5 : -0.5)) }
    }

    /// Clips that play together always fit on one row.
    private func tile(_ width: CGFloat) -> CGFloat { min(74, (width - 36) / CGFloat(max(doc.clips.count, 1)) - 1) }

    private func cell(_ clip: Clip, tile: CGFloat) -> some View {
        let on = clip.id == selected, sequence = doc.layout == .sequence, width = sequence ? max(clip.duration * Self.scale, 8) : tile, n = max(Int((width / 44).rounded(.up)), 1)
        return HStack(spacing: 0) {
            ForEach(0..<n, id: \.self) { i in
                Group { if let image = frames.image(clip, at: clip.start + (Double(i) + 0.5) / Double(n) * clip.length) { Filled(image: image) } else { Theme.panel } }.frame(width: width / CGFloat(n), height: Self.height)
            }
        }
        .frame(width: width, height: Self.height).clipShape(.rect(cornerRadius: 3)).padding(.horizontal, 0.5)
        .overlay { if on { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor, lineWidth: 2.5) } }
        .overlay(alignment: .topLeading) { if !clip.recipe.isUntouched { Image(systemName: "camera.filters").font(.system(size: 9, weight: .bold)).padding(4) } }
        .overlay(alignment: .bottomLeading) { if clip.speed != 1 { Text("\(clip.speed.formatted())×").font(.system(size: 9, weight: .bold, design: .monospaced)).padding(4) } }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 1)
        .contentShape(.rect).onTapGesture { select(on ? nil : clip.id) }
        .overlay(alignment: .leading) { if on && sequence { handle(clip, left: true) } }
        .overlay(alignment: .trailing) { if on && sequence { handle(clip, left: false) } }
        .zIndex(on ? 1 : 0)
        .accessibilityElement().accessibilityLabel("\(clip.kind == .photo ? "Photo" : "Clip") \((doc.clips.firstIndex(of: clip) ?? 0) + 1), \(clip.duration.formatted(.number.precision(.fractionLength(1)))) seconds")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("clip-\(doc.clips.firstIndex(of: clip) ?? 0)").accessibilityAction { select(on ? nil : clip.id) }
    }

    private func handle(_ clip: Clip, left: Bool) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor).frame(width: 13, height: Self.height)
            .overlay { Image(systemName: left ? "chevron.compact.left" : "chevron.compact.right").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.ink) }
            .padding(.horizontal, 12).contentShape(.rect).offset(x: left ? -18 : 18)
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
                trim(clip.id, g.translation.width / Self.scale, left, trimming.isNew(g.startLocation)); _ = trimming.hold(true, g.startLocation)
            }.onEnded { _ in trimming.release() })
            .accessibilityHidden(true)
    }
}
