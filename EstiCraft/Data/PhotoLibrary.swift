import CoreImage
import Photos
import SwiftUI

/// Adds finished files to the Photos app. It asks for permission to add only, never to look.
nonisolated enum PhotoLibrary {
    enum Problem: LocalizedError {
        case denied
        var errorDescription: String? { "EstiCraft is not allowed to add to your photo library. You can allow it in Settings › Apps › EstiCraft › Photos." }
    }

    @concurrent static func add(_ files: [URL], video: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Problem.denied }
        try await PHPhotoLibrary.shared().performChanges {
            for url in files { PHAssetCreationRequest.forAsset().addResource(with: video ? .video : .photo, fileURL: url, options: nil) }
        }
    }
}

@Observable final class SaveProgress {
    var value = 0.0
}

nonisolated enum PhotoExport {
    /// Renders at full size, or smaller when `maxSide` says so, and returns a temporary file.
    @concurrent static func file(_ job: PhotoJob, format: PhotoFormat, maxSide: Int, name: String = "EstiCraft") async throws -> URL {
        guard var image = await job.render(maxPixel: nil) else { throw PhotoFile.Problem.unreadable }
        let longest = max(image.extent.width, image.extent.height)
        if maxSide > 0, longest > CGFloat(maxSide) {
            let k = CGFloat(maxSide) / longest, size = CGSize(width: (image.extent.width * k).rounded(), height: (image.extent.height * k).rounded())
            image = image.transformed(by: .init(scaleX: size.width / image.extent.width, y: size.height / image.extent.height), highQualityDownsample: true).cropped(to: CGRect(origin: .zero, size: size))
        }
        let url = Files.temporary(format.ext).deletingLastPathComponent().appending(path: "\(name)-\(UUID().uuidString.prefix(8)).\(format.ext)")
        try PhotoFile.write(image, to: url, format: format, date: job.date, altered: job.recipe.altersContent)
        return url
    }
}
