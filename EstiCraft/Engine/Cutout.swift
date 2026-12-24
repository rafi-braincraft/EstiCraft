import CoreImage

/// Lifts the subject off a photo and gives it a white die-cut edge, like a sticker.
nonisolated enum Cutout {
    static func make(_ photo: CIImage, mask: CIImage) -> CIImage? {
        let e = photo.extent, u = photo.unit, m = mask.placed(in: e)
        guard let box = bounds(m, e) else { return nil }
        let edge = u * 11, room = box.insetBy(dx: -edge * 1.6, dy: -edge * 1.6)
        let grown = m.cropped(to: e).composited(over: CIImage.gray(0, e.insetBy(dx: -edge * 3, dy: -edge * 3)))
            .applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": edge]).applyingGaussianBlur(sigma: u * 1.1)
        let clear = CIImage(color: .clear)
        func through(_ image: CIImage, _ mask: CIImage) -> CIImage { image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask]) }
        return through(photo, m.soft(u * 0.7)).cropped(to: e).composited(over: through(CIImage(color: .white).cropped(to: room), grown)).cropped(to: room)
            .transformed(by: .init(translationX: -room.minX, y: -room.minY))
    }

    private static func bounds(_ mask: CIImage, _ e: CGRect) -> CGRect? {
        guard let m = Heal.Bitmap(mask, e, min(1, 240 / max(e.width, e.height)), Renderer.context) else { return nil }
        var x0 = m.w, x1 = -1, y0 = m.h, y1 = -1
        for y in 0..<m.h { for x in 0..<m.w where m.px[(y * m.w + x) * 4] > 90 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0 else { return nil }
        let sx = e.width / CGFloat(m.w), sy = e.height / CGFloat(m.h)
        return CGRect(x: e.minX + CGFloat(x0) * sx, y: e.minY + CGFloat(m.h - 1 - y1) * sy, width: CGFloat(x1 - x0 + 1) * sx, height: CGFloat(y1 - y0 + 1) * sy)
    }
}
