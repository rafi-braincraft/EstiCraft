import CoreImage
import Foundation
import SwiftData
import UIKit

enum ProjectKind: String, Codable, CaseIterable { case photo, montage, canvas }

/// One frame on the contact sheet. The heavy parts live as files in the project's own folder.
@Model final class Project {
    @Attribute(.unique) var id = UUID()
    var kindName = ProjectKind.photo.rawValue
    var title = ""
    var createdAt = Date.now
    var updatedAt = Date.now
    /// When the photo was taken, for the date stamp.
    var takenAt: Date?
    /// Name of the original inside the project folder. Never overwritten.
    var file: String?
    /// An `EditRecipe`, `MontageDocument` or `CanvasDocument`, as JSON.
    @Attribute(.externalStorage) var payload = Data()
    var width = 1.0
    var height = 1.0
    var duration = 0.0
    var isEdited = false
    var savedAt: Date?
    /// Counts up whenever the thumbnail is redrawn.
    var stamp = 0

    init(kind: ProjectKind, title: String = "", payload: Data, size: CGSize) {
        kindName = kind.rawValue; self.title = title; self.payload = payload; width = size.width; height = size.height
    }

    var kind: ProjectKind { ProjectKind(rawValue: kindName) ?? .photo }
    func decode<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: payload) }
    var recipe: EditRecipe { decode(EditRecipe.self) ?? EditRecipe() }
    func url(_ file: String) -> URL { Files.url(id, file) }
}

/// An edit saved to use again.
@Model final class Preset {
    @Attribute(.unique) var id = UUID()
    var name = ""
    var color = "#FF4B2B"
    var order = 0
    var recipeData = Data()

    init(name: String, color: String, order: Int, recipe: EditRecipe) {
        self.name = name; self.color = color; self.order = order; recipeData = JSON.encode(recipe)
    }

    var recipe: EditRecipe { (try? JSONDecoder().decode(EditRecipe.self, from: recipeData)) ?? EditRecipe() }
}

/// Keys are sorted so that equal documents give equal bytes, which is how an unchanged project is recognised.
nonisolated enum JSON {
    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }
}

/// Where project files live. Backed up with the device, hidden from the Files app.
nonisolated enum Files {
    static let root: URL = {
        let base = ProcessInfo.processInfo.arguments.contains("-inMemory") ? URL.temporaryDirectory.appending(path: "UITest") : URL.applicationSupportDirectory
        return base.appending(path: "Projects", directoryHint: .isDirectory)
    }()

    static func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    static func url(_ id: UUID, _ file: String) -> URL { folder(id).appending(path: file) }

    static func make(_ id: UUID) throws { try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true) }

    /// Moves a temporary file into the project under a fresh name.
    static func adopt(_ temporary: URL, into id: UUID) throws -> String {
        try make(id)
        let name = UUID().uuidString.prefix(8) + "." + (temporary.pathExtension.isEmpty ? "dat" : temporary.pathExtension.lowercased())
        try FileManager.default.moveItem(at: temporary, to: url(id, String(name)))
        return String(name)
    }

    static func temporary(_ ext: String) -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Work", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: UUID().uuidString + "." + ext)
    }

    /// Leftovers from exports and imports that never finished.
    static func sweep() { try? FileManager.default.removeItem(at: URL.temporaryDirectory.appending(path: "Work")) }

    static var size: Int64 {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
    }
}

/// Everything needed to draw one photo project away from the main thread.
nonisolated struct PhotoJob: Sendable {
    static let previewSide: CGFloat = 1600

    var id: UUID
    var file: String
    var recipe: EditRecipe
    var date: Date

    /// `maxPixel` nil reads the original lazily at full size.
    @concurrent func source(maxPixel: CGFloat?) async -> RenderSource? {
        let url = Files.url(id, file)
        var image: CIImage?
        if let maxPixel {
            image = PhotoFile.decode(url, maxPixel: maxPixel).map { CIImage(cgImage: $0) }
        } else {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        guard var image else { return nil }
        image = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        return RenderSource(image: image, date: date, patches: Self.patches(id, recipe))
    }

    static func patches(_ id: UUID, _ recipe: EditRecipe) -> [String: CIImage] {
        Dictionary(recipe.patches.compactMap { p in CIImage(contentsOf: Files.url(id, p.file)).map { (p.file, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    @concurrent func analysis() async -> Analysis {
        guard let cg = PhotoFile.decode(Files.url(id, file), maxPixel: 1280) else { return .empty }
        return await Analysis.run(cg, depth: PhotoFile.depth(Files.url(id, file)))
    }

    /// The finished picture, with faces and subject looked up only when the recipe uses them.
    @concurrent func render(maxPixel: CGFloat?) async -> CIImage? {
        guard var source = await source(maxPixel: maxPixel) else { return nil }
        if recipe.needsAnalysis { source.analysis = await analysis() }
        return Renderer.render(source, recipe)
    }
}

nonisolated extension EditRecipe {
    var needsAnalysis: Bool {
        scene != nil || texts.contains(where: \.behindSubject) || choices["borders"] == "sampled"
            || camera.flatMap { ContentPack.shared.look($0.id) }?.parts?.contains { $0.id == "flash" } == true
            || ContentPack.shared.tools.contains { $0.needs != nil && isActive($0) }
    }

    /// True when the picture shows something the camera did not record, which the saved file has to say.
    var altersContent: Bool {
        scene != nil || !patches.isEmpty || choices["studio"] != nil || values["refocus.blur"] != nil
            || ContentPack.shared.tools.contains { $0.needs == "face" && isActive($0) }
    }
}

/// Adds, copies and removes projects, and keeps their thumbnails.
@Observable final class Library {
    let context: ModelContext
    /// Edits waiting to be pasted onto other photos.
    var clipboard: EditRecipe?
    @ObservationIgnored private let thumbs = NSCache<NSString, UIImage>()

    init(_ context: ModelContext) { self.context = context; thumbs.countLimit = 300 }

    // MARK: Adding

    /// Takes ownership of a temporary photo file.
    func addPhoto(_ temporary: URL) async throws -> Project {
        guard let info = PhotoFile.info(temporary) else { throw PhotoFile.Problem.unreadable }
        let project = Project(kind: .photo, payload: JSON.encode(EditRecipe()), size: info.size)
        project.file = try Files.adopt(temporary, into: project.id)
        project.takenAt = info.date
        guard await drawThumb(project) else { try? FileManager.default.removeItem(at: Files.folder(project.id)); throw PhotoFile.Problem.unreadable }
        context.insert(project); save()
        return project
    }

    func add<T: Encodable>(_ kind: ProjectKind, id: UUID = UUID(), title: String, document: T, size: CGSize) -> Project {
        let project = Project(kind: kind, title: title, payload: JSON.encode(document), size: size)
        project.id = id
        try? Files.make(id)
        context.insert(project); save()
        return project
    }

    // MARK: Changing

    func update<T: Encodable>(_ project: Project, _ document: T, edited: Bool = true) {
        let data = JSON.encode(document)
        guard data != project.payload else { return }
        project.payload = data; project.isEdited = edited; project.updatedAt = .now; project.savedAt = nil
        save()
    }

    func paste(onto projects: [Project]) async {
        guard let clipboard else { return }
        for p in projects where p.kind == .photo {
            var r = p.recipe
            r.paste(clipboard)
            update(p, r, edited: !r.isUntouched)
            await drawThumb(p)
        }
    }

    func duplicate(_ project: Project) {
        let copy = Project(kind: project.kind, title: project.title, payload: project.payload, size: CGSize(width: project.width, height: project.height))
        copy.file = project.file; copy.takenAt = project.takenAt; copy.duration = project.duration; copy.isEdited = project.isEdited
        guard (try? FileManager.default.copyItem(at: Files.folder(project.id), to: Files.folder(copy.id))) != nil else { return }
        context.insert(copy); save()
    }

    func delete(_ projects: [Project]) {
        for p in projects { try? FileManager.default.removeItem(at: Files.folder(p.id)); context.delete(p) }
        save()
    }

    func addPreset(_ name: String, color: String, recipe: EditRecipe) {
        let last = (try? context.fetch(FetchDescriptor<Preset>()))?.map(\.order).max() ?? 0
        context.insert(Preset(name: name, color: color, order: last + 1, recipe: recipe.transferable)); save()
    }

    func save() { try? context.save() }
    var isEmpty: Bool { (try? context.fetchCount(FetchDescriptor<Project>())) == 0 }

    // MARK: Thumbnails

    func thumb(_ project: Project) -> UIImage? {
        let key = "\(project.id)-\(project.stamp)" as NSString
        if let hit = thumbs.object(forKey: key) { return hit }
        guard let image = UIImage(contentsOfFile: project.url("thumb.jpg").path) else { return nil }
        thumbs.setObject(image, forKey: key)
        return image
    }

    func setThumb(_ project: Project, _ image: CGImage) {
        try? UIImage(cgImage: image).jpegData(compressionQuality: 0.85)?.write(to: project.url("thumb.jpg"), options: .atomic)
        project.stamp += 1; save()
    }

    @discardableResult func drawThumb(_ project: Project) async -> Bool {
        guard let job = job(project) else { return false }
        guard let image = await Self.small(job) else { return false }
        setThumb(project, image)
        return true
    }

    @concurrent nonisolated private static func small(_ job: PhotoJob) async -> CGImage? {
        await job.render(maxPixel: 560).flatMap { Renderer.cgImage($0, colorSpace: Renderer.srgb) }
    }

    func job(_ project: Project, recipe: EditRecipe? = nil) -> PhotoJob? {
        project.file.map { PhotoJob(id: project.id, file: $0, recipe: recipe ?? project.recipe, date: project.takenAt ?? project.createdAt) }
    }
}
