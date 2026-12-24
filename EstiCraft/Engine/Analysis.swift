import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Vision

/// What the phone found in a photo. Everything is computed on the device and kept in memory only.
nonisolated final class Analysis: @unchecked Sendable {
    let faces: [FaceMap]
    /// Greyscale mask of the people, or of the main object when there are none. Any size.
    let subject: CIImage?
    /// Greyscale distance from a portrait photo, 1 near and 0 far.
    let depth: CIImage?
    let average: RGB
    private let cache = Locked<[Int: [FaceRegion]]>([:])

    static let empty = Analysis()

    init(faces: [FaceMap] = [], subject: CIImage? = nil, depth: CIImage? = nil, average: RGB = RGB("#808080")) {
        self.faces = faces; self.subject = subject; self.depth = depth; self.average = average
    }

    func regions(for size: CGSize) -> [FaceRegion] {
        let key = Int(size.width) << 20 | Int(size.height)
        return cache.withLock { store in
            if let hit = store[key] { return hit }
            let made = faces.map { FaceRegion($0, size: size) }
            store[key] = made
            return made
        }
    }

    @concurrent static func run(_ cg: CGImage, depth: CIImage? = nil) async -> Analysis {
        async let faces = findFaces(cg)
        async let subject = findSubject(cg)
        return await Analysis(faces: faces, subject: subject, depth: depth, average: average(CIImage(cgImage: cg)))
    }

    static func average(_ image: CIImage) -> RGB {
        var px = [UInt8](repeating: 0, count: 4)
        let f = CIFilter.areaAverage()
        f.inputImage = image; f.extent = image.extent
        Renderer.context.render(f.outputImage!, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: Renderer.srgb)
        return RGB(String(format: "#%02X%02X%02X", px[0], px[1], px[2]))
    }

    @concurrent static func findFaces(_ cg: CGImage) async -> [FaceMap] {
        let request = VNDetectFaceLandmarksRequest()
        request.constellation = .constellation76Points
        request.preferCPUOnSimulator()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        let size = CGSize(width: cg.width, height: cg.height)
        return (request.results ?? []).filter { $0.confidence > 0.4 && $0.boundingBox.width > 0.04 }.prefix(6).compactMap { face in
            guard let l = face.landmarks, let contour = l.faceContour, let le = l.leftEye, let re = l.rightEye, let lb = l.leftEyebrow, let rb = l.rightEyebrow,
                  let nose = l.nose, let outer = l.outerLips, let inner = l.innerLips else { return nil }
            func unit(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] { r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) } }
            func middle(_ p: [CGPoint]) -> CGPoint { CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count)) }
            var jaw = unit(contour), a = (unit(le), unit(lb)), b = (unit(re), unit(rb))
            // Vision names eyes from the person's side. The reshaping code wants image left and right.
            if middle(a.0).x > middle(b.0).x { swap(&a, &b) }
            if let first = jaw.first, let last = jaw.last, first.x > last.x { jaw.reverse() }
            let left = l.leftPupil.map(unit), right = l.rightPupil.map(unit)
            let pupils = [left, right].compactMap { $0?.first }.sorted { $0.x < $1.x }
            return FaceMap(contour: jaw, leftEye: a.0, rightEye: b.0, leftBrow: a.1, rightBrow: b.1, nose: unit(nose), outerLips: unit(outer), innerLips: unit(inner),
                           leftPupil: pupils.count == 2 ? pupils[0] : middle(a.0), rightPupil: pupils.count == 2 ? pupils[1] : middle(b.0))
        }
    }

    @concurrent static func findSubject(_ cg: CGImage) async -> CIImage? {
        let handler = VNImageRequestHandler(cgImage: cg)
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .accurate; person.outputPixelFormat = kCVPixelFormatType_OneComponent8
        person.preferCPUOnSimulator()
        try? handler.perform([person])
        if let buffer = person.results?.first?.pixelBuffer {
            let mask = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            if coverage(mask) > 0.015 { return mask }
        }
        let object = VNGenerateForegroundInstanceMaskRequest()
        object.preferCPUOnSimulator()
        try? handler.perform([object])
        guard let found = object.results?.first, let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        return (0.01...0.97).contains(coverage(mask)) ? mask : nil
    }

    /// Share of the frame a mask covers.
    static func coverage(_ mask: CIImage) -> Double {
        var v = [Float](repeating: 0, count: 4)
        let f = CIFilter.areaAverage()
        f.inputImage = mask; f.extent = mask.extent
        Renderer.context.render(f.outputImage!, toBitmap: &v, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double(v[0])
    }
}

nonisolated extension VNRequest {
    /// The simulator has no neural engine and some models refuse to start on its GPU.
    func preferCPUOnSimulator() {
        #if targetEnvironment(simulator)
        guard let stages = try? supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) { setComputeDevice(cpu, for: stage) }
        }
        #endif
    }
}
