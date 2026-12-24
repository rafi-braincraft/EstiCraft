import SwiftData
import SwiftUI

@main
struct EstiCraftApp: App {
    private let container: ModelContainer
    @State private var library: Library
    @State private var store = Store()
    @State private var prefs = Prefs()

    init() {
        // `-inMemory` starts with an empty studio and leaves nothing behind. Tests use it.
        let memory = ProcessInfo.processInfo.arguments.contains("-inMemory")
        if memory { try? FileManager.default.removeItem(at: Files.root) }
        let made = Self.open(memory: memory)
        container = made
        _library = State(initialValue: Library(made.mainContext))
        Files.sweep()
        if let url = AppConfig.contentURL { Task { await ContentFiles.refresh(from: url) } }
    }

    private static func open(memory: Bool) -> ModelContainer {
        // On a fresh install this folder does not exist yet, and the database logs a page of errors before making it.
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        do { return try ModelContainer(for: Project.self, Preset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: memory)) } catch { fatalError("The studio database could not be opened: \(error)") }
    }

    var body: some Scene {
        WindowGroup { RootView().environment(library).environment(store).environment(prefs).modelContainer(container) }
    }
}
