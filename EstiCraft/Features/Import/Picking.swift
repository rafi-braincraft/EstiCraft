import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo or video copied out of the picker into a temporary file.
nonisolated struct PickedMedia: Sendable {
    var url: URL
    var isVideo: Bool

    /// `motion` keeps a Live Photo moving. Otherwise its still picture is used.
    static func load(_ item: PhotosPickerItem, motion: Bool = false) async -> PickedMedia? {
        if motion, item.supportedContentTypes.contains(where: { $0.conforms(to: .livePhoto) }), let live = try? await item.loadTransferable(type: PHLivePhoto.self), let url = await movie(in: live) {
            return PickedMedia(url: url, isVideo: true)
        }
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            return (try? await item.loadTransferable(type: MovieFile.self)).map { PickedMedia(url: $0.url, isVideo: true) }
        }
        return (try? await item.loadTransferable(type: ImageFile.self)).map { PickedMedia(url: $0.url, isVideo: false) }
    }

    private static func movie(in live: PHLivePhoto) async -> URL? {
        guard let part = PHAssetResource.assetResources(for: live).first(where: { $0.type == .fullSizePairedVideo }) ?? PHAssetResource.assetResources(for: live).first(where: { $0.type == .pairedVideo }) else { return nil }
        let url = Files.temporary("mov")
        return (try? await PHAssetResourceManager.default().writeData(for: part, toFile: url, options: nil)) == nil ? nil : url
    }

    fileprivate static func copy(_ file: ReceivedTransferredFile) throws -> URL {
        let url = Files.temporary(file.file.pathExtension)
        try FileManager.default.copyItem(at: file.file, to: url)
        return url
    }
}

nonisolated private struct ImageFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(importedContentType: .image) { ImageFile(url: try PickedMedia.copy($0)) } }
}

nonisolated private struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(importedContentType: .movie) { MovieFile(url: try PickedMedia.copy($0)) } }
}

/// The system camera. Only offered where there is one.
struct CameraView: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    let finished: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera; c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finished: (URL?) -> Void
        init(finished: @escaping (URL?) -> Void) { self.finished = finished }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let url = Files.temporary("heic")
            guard let image = info[.originalImage] as? UIImage, let data = image.heicData() ?? image.jpegData(compressionQuality: 0.95), (try? data.write(to: url)) != nil else { finished(nil); return }
            finished(url)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finished(nil) }
    }
}
