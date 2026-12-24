import CoreImage
import MetalKit
import SwiftUI

/// Draws a Core Image picture straight to the screen, only when it changes.
struct MetalPreview: UIViewRepresentable {
    var image: CIImage?
    /// Where the picture goes, in points.
    var rect: CGRect

    func makeCoordinator() -> Painter { Painter() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: Renderer.device)
        view.delegate = context.coordinator
        view.isPaused = true; view.enableSetNeedsDisplay = true
        view.framebufferOnly = false; view.isOpaque = false; view.backgroundColor = .clear
        view.colorPixelFormat = .bgra8Unorm
        (view.layer as? CAMetalLayer)?.colorspace = Renderer.p3
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.image = image; context.coordinator.rect = rect
        view.setNeedsDisplay()
    }

    final class Painter: NSObject, MTKViewDelegate {
        var image: CIImage?
        var rect = CGRect.zero
        private let queue = Renderer.device?.makeCommandQueue()

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, let buffer = queue?.makeCommandBuffer() else { return }
            let size = view.drawableSize, k = view.bounds.width > 0 ? size.width / view.bounds.width : 1
            let target = CIRenderDestination(width: Int(size.width), height: Int(size.height), pixelFormat: view.colorPixelFormat, commandBuffer: buffer) { drawable.texture }
            target.colorSpace = Renderer.p3
            var frame = CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: size))
            if let image, rect.width > 0 {
                let to = CGRect(x: rect.minX * k, y: size.height - rect.maxY * k, width: rect.width * k, height: rect.height * k)
                frame = image.placed(in: to).composited(over: frame).cropped(to: CGRect(origin: .zero, size: size))
            }
            _ = try? Renderer.context.startTask(toRender: frame, to: target)
            buffer.present(drawable); buffer.commit()
        }
    }
}

/// The photo with pinch, pan and hold-to-compare, plus whatever overlay the current section needs.
struct Stage: View {
    @Bindable var session: EditSession
    var heal: ([HealStroke]) -> Void = { _ in }
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var pinchGrip = Grip<(zoom: Double, offset: CGSize)>()
    @State private var panGrip = Grip<CGSize>()

    var body: some View {
        GeometryReader { geo in
            let picture = session.picture
            let rect = Self.fit(picture?.extent.size ?? .zero, in: geo.size, inset: session.section == .crop ? 22 : 0, zoom: zoom, offset: offset)
            ZStack {
                MetalPreview(image: picture, rect: rect)
                    .accessibilityElement().accessibilityLabel("Photo preview").accessibilityIdentifier("preview")
                    .gesture(pan(geo.size)).simultaneousGesture(pinch(geo.size))
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { if case .second = $0 { compare(true) } }.onEnded { _ in compare(false) })
                    .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = 1; offset = .zero } }
                switch session.section {
                case .crop: CropOverlay(session: session, frame: rect)
                case .heal: HealOverlay(frame: rect, zoom: zoom, blocked: !pinchGrip.isIdle, finish: heal).simultaneousGesture(pinch(geo.size))
                case .text: TextOverlay(session: session, frame: session.photoFrame(in: rect, of: picture?.extent.size ?? .zero))
                default: EmptyView()
                }
                if session.comparing {
                    Text("ORIGINAL").font(Theme.mark).padding(6).background(.black.opacity(0.6), in: .rect(cornerRadius: 3)).frame(maxHeight: .infinity, alignment: .top).padding(.top, 10)
                }
            }
            .clipped()
        }
        .onChange(of: session.section) { zoom = 1; offset = .zero }
    }

    private func compare(_ on: Bool) {
        guard ![.crop, .heal, .text].contains(session.section), session.comparing != on else { return }
        session.comparing = on
    }

    static func fit(_ image: CGSize, in box: CGSize, inset: CGFloat = 0, zoom: Double = 1, offset: CGSize = .zero) -> CGRect {
        guard image.width > 0, image.height > 0, box.width > inset * 2, box.height > inset * 2 else { return .zero }
        let k = min((box.width - inset * 2) / image.width, (box.height - inset * 2) / image.height) * zoom
        let size = CGSize(width: image.width * k, height: image.height * k)
        return CGRect(x: (box.width - size.width) / 2 + offset.width, y: (box.height - size.height) / 2 + offset.height, width: size.width, height: size.height)
    }

    /// Zooms in on the spot between the fingers.
    private func pinch(_ box: CGSize) -> some Gesture {
        MagnifyGesture().onChanged { g in
            let was = pinchGrip.hold((zoom, offset), g.startLocation), new = min(max(was.zoom * g.magnification, 1), 6)
            let x = g.startLocation.x - box.width / 2, y = g.startLocation.y - box.height / 2
            zoom = new
            offset = held(CGSize(width: x - (x - was.offset.width) / was.zoom * new, height: y - (y - was.offset.height) / was.zoom * new), box)
        }.onEnded { _ in pinchGrip.release() }
    }

    /// Keeps the photo from being moved out of view.
    private func held(_ o: CGSize, _ box: CGSize) -> CGSize {
        let x = box.width * (zoom - 1) / 2, y = box.height * (zoom - 1) / 2
        return CGSize(width: min(max(o.width, -x), x), height: min(max(o.height, -y), y))
    }

    private func pan(_ box: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8).onChanged { g in
            // While two fingers zoom, the zoom decides where the photo goes.
            guard zoom > 1, pinchGrip.isIdle else { panGrip.release(); return }
            let was = panGrip.hold(CGSize(width: offset.width - g.translation.width, height: offset.height - g.translation.height), g.startLocation)
            offset = held(CGSize(width: was.width + g.translation.width, height: was.height + g.translation.height), box)
        }.onEnded { _ in panGrip.release() }
    }
}

// MARK: - Crop

struct CropOverlay: View {
    @Bindable var session: EditSession
    let frame: CGRect
    @State private var grip = Grip<CGRect>()

    var body: some View {
        let c = session.recipe.crop.rect
        let box = CGRect(x: frame.minX + c.minX * frame.width, y: frame.minY + c.minY * frame.height, width: c.width * frame.width, height: c.height * frame.height)
        ZStack {
            Path { $0.addRect(frame); $0.addRect(box) }.fill(.black.opacity(0.6), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Path { p in
                for i in 1...2 {
                    let t = CGFloat(i) / 3
                    p.move(to: CGPoint(x: box.minX + box.width * t, y: box.minY)); p.addLine(to: CGPoint(x: box.minX + box.width * t, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: box.minY + box.height * t)); p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * t))
                }
            }.stroke(.white.opacity(0.35), lineWidth: 0.7).allowsHitTesting(false)
            Rectangle().strokeBorder(.white, lineWidth: 1).contentShape(.rect).frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                .gesture(drag(.zero)).accessibilityLabel("Crop frame")
            ForEach([CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: -1, y: 1), CGPoint(x: 1, y: 1)], id: \.debugDescription) { corner in
                Path { p in p.move(to: CGPoint(x: 22 + corner.x * 1.5, y: 22 - corner.y * 18)); p.addLine(to: CGPoint(x: 22 + corner.x * 1.5, y: 22 + corner.y * 1.5)); p.addLine(to: CGPoint(x: 22 - corner.x * 18, y: 22 + corner.y * 1.5)) }
                    .stroke(.white, lineWidth: 4).frame(width: 44, height: 44).contentShape(.rect)
                    .position(x: corner.x < 0 ? box.minX : box.maxX, y: corner.y < 0 ? box.minY : box.maxY)
                    .gesture(drag(corner)).accessibilityHidden(true)
            }
        }
    }

    private func drag(_ corner: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1).onChanged { g in
            if grip.isNew(g.startLocation) { session.checkpoint() }
            let was = grip.hold(session.recipe.crop.rect, g.startLocation)
            let d = CGSize(width: g.translation.width / frame.width, height: g.translation.height / frame.height)
            session.recipe.crop.rect = CropState.drag(was, corner: corner, by: d, ratio: session.cropRatio.map { $0 / (frame.width / frame.height) })
        }.onEnded { _ in grip.release() }
    }
}

extension EditSession {
    /// The photo's own place inside the preview, which is smaller when a border surrounds it.
    func photoFrame(in rect: CGRect, of picture: CGSize) -> CGRect {
        guard let source, picture.width > 0 else { return rect }
        let style = recipe.choices["borders"] ?? recipe.camera.flatMap { ContentPack.shared.look($0.id)?.parts?.first { $0.id == "frame" }?.option }
        let r = Borders.photoRect(style, photo: recipe.crop.outputSize(source.image.extent.size), framed: picture)
        return CGRect(x: rect.minX + r.minX * rect.width, y: rect.minY + r.minY * rect.height, width: r.width * rect.width, height: r.height * rect.height)
    }

    /// Width over height the crop is locked to, worked out from the shape picked in the panel.
    var cropRatio: CGFloat? {
        guard let source, let shape = cropShape else { return nil }
        let f = recipe.crop.frameSize(source.image.extent.size)
        return shape == 0 ? f.width / f.height : shape
    }
}

// MARK: - Heal

struct HealStroke: Hashable, Sendable { var points: [CGPoint]; var width: Double }

struct HealOverlay: View {
    let frame: CGRect
    /// The brush keeps its size on screen, so zooming in makes it finer.
    let zoom: Double
    /// Two fingers are zooming, so nothing should be painted.
    let blocked: Bool
    let finish: ([HealStroke]) -> Void
    @AppStorage("brush") private var brush = 0.3
    @State private var points: [CGPoint] = []
    @State private var origin: CGPoint?
    /// This touch became a zoom, so it paints nothing, not even after the second finger lifts.
    @State private var spoiled = false

    var body: some View {
        let width = min(frame.width, frame.height) * HealPanel.width(brush) / zoom
        Canvas { ctx, _ in
            guard let first = points.first else { return }
            var p = Path(); p.move(to: first); points.forEach { p.addLine(to: $0) }
            ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        .contentShape(.rect)
        .onChange(of: blocked) { if blocked { points = []; spoiled = true } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            if origin != g.startLocation { points = []; origin = g.startLocation; spoiled = blocked }
            if !spoiled { points.append(g.location) }
        }.onEnded { _ in
            origin = nil
            guard !spoiled, !points.isEmpty else { return }
            let unit = points.map { CGPoint(x: ($0.x - frame.minX) / frame.width, y: ($0.y - frame.minY) / frame.height) }
            points = []
            finish([HealStroke(points: unit, width: HealPanel.width(brush) / zoom)])
        })
        .accessibilityLabel("Brush over something to remove it").accessibilityIdentifier("heal")
    }
}

// MARK: - Text

struct TextOverlay: View {
    @Bindable var session: EditSession
    let frame: CGRect
    @State private var moving = Grip<CGPoint>()
    @State private var scaling = Grip<Double>()
    @State private var turning = Grip<Double>()

    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).onTapGesture { session.textID = nil }
            ForEach(session.recipe.texts) { layer in
                let short = min(frame.width, frame.height)
                let art = TextRaster.image(layer, short: short * 2, wrap: frame.width * 2 * 0.94)
                let size = CGSize(width: CGFloat(art?.width ?? 80) / 2, height: CGFloat(art?.height ?? 40) / 2)
                Rectangle().fill(.white.opacity(0.001)).frame(width: max(size.width, 44), height: max(size.height, 44))
                    .overlay { if session.textID == layer.id { Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])) } }
                    .rotationEffect(.degrees(layer.rotation))
                    .position(x: frame.minX + layer.center.x * frame.width, y: frame.minY + layer.center.y * frame.height)
                    .onTapGesture { session.textID = layer.id }
                    .gesture(move(layer)).simultaneousGesture(scale(layer)).simultaneousGesture(rotate(layer))
                    .accessibilityLabel("Text: \(layer.text)").accessibilityAddTraits(session.textID == layer.id ? .isSelected : [])
            }
        }
    }

    /// Two fingers move, scale and turn at once. Together they make one step to undo.
    private func begin(_ layer: TextLayer, _ new: Bool) {
        guard new else { return }
        let first = moving.isIdle && scaling.isIdle && turning.isIdle
        session.textID = layer.id
        if first { session.checkpoint() }
    }

    private func move(_ layer: TextLayer) -> some Gesture {
        DragGesture(minimumDistance: 2).onChanged { g in
            begin(layer, moving.isNew(g.startLocation))
            guard var now = session.text else { return }
            let was = moving.hold(now.center, g.startLocation)
            var x = was.x + g.translation.width / frame.width, y = was.y + g.translation.height / frame.height
            if abs(x - 0.5) < 0.012 { x = 0.5 }; if abs(y - 0.5) < 0.012 { y = 0.5 }
            now.center = CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1)); session.text = now
        }.onEnded { _ in moving.release() }
    }

    private func scale(_ layer: TextLayer) -> some Gesture {
        MagnifyGesture().onChanged { g in
            begin(layer, scaling.isNew(g.startLocation))
            guard var now = session.text else { return }
            now.scale = min(max(scaling.hold(now.scale, g.startLocation) * g.magnification, 0.2), 6); session.text = now
        }.onEnded { _ in scaling.release() }
    }

    private func rotate(_ layer: TextLayer) -> some Gesture {
        RotateGesture().onChanged { g in
            begin(layer, turning.isNew(g.startLocation))
            guard var now = session.text else { return }
            var a = turning.hold(now.rotation, g.startLocation) + g.rotation.degrees
            if abs(a - (a / 90).rounded() * 90) < 3 { a = (a / 90).rounded() * 90 }
            now.rotation = a; session.text = now
        }.onEnded { _ in turning.release() }
    }
}
