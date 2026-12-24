import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum PhotoFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case heic, jpeg
    var id: String { rawValue }
    var title: String { self == .heic ? "HEIC" : "JPEG" }
    var type: UTType { self == .heic ? .heic : .jpeg }
    var ext: String { self == .heic ? "heic" : "jpg" }
}

/// Reading and writing photo files.
nonisolated enum PhotoFile {
    struct Info: Sendable { var size: CGSize; var date: Date? }
    enum Problem: LocalizedError {
        case unreadable
        var errorDescription: String? { "This photo could not be opened. It may be damaged or in a format iOS does not support." }
    }

    /// Upright pixel size and the moment the photo was taken, without decoding it.
    static func info(_ url: URL) -> Info? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        let turned = (p[kCGImagePropertyOrientation] as? UInt32 ?? 1) > 4
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let stamp = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
        return Info(size: turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h), date: stamp.flatMap { exifDate.date(from: $0) })
    }

    /// Decodes upright, no larger than `maxPixel` on the longest side.
    static func decode(_ url: URL, maxPixel: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Distance recorded by Portrait mode, scaled so that 1 is nearest.
    static func depth(_ url: URL) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDisparity) as? [AnyHashable: Any],
              var data = try? AVDepthData(fromDictionaryRepresentation: info) else { return nil }
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let raw = p?[kCGImagePropertyOrientation] as? UInt32, let o = CGImagePropertyOrientation(rawValue: raw) { data = data.applyingExifOrientation(o) }
        let map = data.converting(toDepthDataType: kCVPixelFormatType_DisparityFloat32).depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly); defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map) / 4
        guard let base = CVPixelBufferGetBaseAddress(map)?.assumingMemoryBound(to: Float.self) else { return nil }
        var out = [Float](repeating: 0, count: w * h), lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for y in 0..<h { for x in 0..<w { let v = base[y * row + x]; if v.isFinite { lo = min(lo, v); hi = max(hi, v); out[y * w + x] = v } } }
        guard hi > lo else { return nil }
        for i in out.indices { out[i] = min(max((out[i] - lo) / (hi - lo), 0), 1) }
        return CIImage(bitmapData: out.withUnsafeBytes { Data($0) }, bytesPerRow: w * 4, size: CGSize(width: w, height: h), format: .Rf, colorSpace: nil)
    }

    /// Location and device details are left out on purpose. `altered` adds the standard label that tells
    /// other apps the picture was changed by an algorithm, not only developed.
    static func write(_ image: CIImage, to url: URL, format: PhotoFormat, quality: Double = 0.92, date: Date?, altered: Bool) throws {
        var properties: [CFString: Any] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "EstiCraft"]]
        if let date { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: exifDate.string(from: date)] }
        if altered {
            properties[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCExtDigitalSourceType: "http://cv.iptc.org/newscodes/digitalsourcetype/algorithmicallyEnhanced"]
        }
        let options: [CFString: Any] = properties.merging([kCGImageDestinationLossyCompressionQuality: quality]) { a, _ in a }
        guard let cg = Renderer.context.createCGImage(image, from: image.extent, format: .RGBX8, colorSpace: Renderer.p3, deferred: false),
              let out = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else { throw Problem.unreadable }
        CGImageDestinationAddImage(out, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw Problem.unreadable }
    }

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()
}
