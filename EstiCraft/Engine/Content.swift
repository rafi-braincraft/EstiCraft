import Foundation

/// Tools, looks, cameras, scenes and templates, described as data.
///
/// The JSON files in `Resources` are the built-in copy. When `AppConfig.contentURL` is set, a newer
/// copy from the server takes over at the next launch, so the catalogue can grow without an app update.
nonisolated struct ContentPack: Sendable {
    var groups: [ToolGroup]
    var looks: [Look]
    var cameras: [Look]
    var scenes: [SceneSpec]
    var templates: [TemplateSpec]

    static let shared = ContentPack.load()

    let tools: [ToolSpec]
    private let controls: [String: ControlSpec]
    private let looksByID: [String: Look]

    init(groups: [ToolGroup], looks: [Look], cameras: [Look], scenes: [SceneSpec], templates: [TemplateSpec]) {
        self.groups = groups; self.looks = looks; self.cameras = cameras; self.scenes = scenes; self.templates = templates
        tools = groups.flatMap(\.tools)
        controls = Dictionary(tools.flatMap(\.controls).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        looksByID = Dictionary((looks + cameras).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func control(_ id: String) -> ControlSpec? { controls[id] }
    func tool(_ id: String) -> ToolSpec? { tools.first { $0.id == id } }
    func look(_ id: String) -> Look? { looksByID[id] }
    func scene(_ id: String) -> SceneSpec? { scenes.first { $0.id == id } }

    static func load() -> ContentPack {
        let tools: ToolsFile = ContentFiles.decode("tools")
        let looks: LooksFile = ContentFiles.decode("looks")
        let templates: TemplatesFile = ContentFiles.decode("templates")
        return ContentPack(groups: tools.groups, looks: looks.looks, cameras: looks.cameras, scenes: looks.scenes, templates: templates.templates)
    }
}

// MARK: - Tools

nonisolated struct ToolGroup: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var tools: [ToolSpec]
}

nonisolated struct ToolSpec: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var icon: String
    var pro: Bool?
    var photoOnly: Bool?
    /// What the tool has to find in the photo first: `face` or `subject`.
    var needs: String?
    /// True when the sliders work without an option being chosen.
    var mixed: Bool?
    var controls: [ControlSpec]
    var options: [OptionSpec]?
}

nonisolated struct ControlSpec: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var min = 0.0
    var max = 1.0
    var def = 0.0
    /// True for a slider that only shapes the tool and does nothing by itself.
    var gate: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        c.fill(&min, .min); c.fill(&max, .max); c.fill(&def, .def); c.fill(&gate, .gate)
    }
}

nonisolated struct OptionSpec: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var pro: Bool?
    var color: String?
}

// MARK: - Looks, cameras and scenes

nonisolated struct Look: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var group: String
    var pro: Bool?
    var chip: String
    /// One or two sentences for the story card, and what the look suits.
    var story: String
    var best: String
    /// Taste profiles this look belongs to.
    var tastes: [String]?
    var grade: Grade
    /// Cameras only: built-in effects and their strength, in the order the sliders appear.
    var parts: [CameraPart]?
}

nonisolated struct CameraPart: Codable, Hashable, Sendable {
    var id: String
    var amount: Double
    var option: String?

    var title: String { id.prefix(1).uppercased() + id.dropFirst() }
}

nonisolated struct SceneSpec: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var pro: Bool?
    var chip: String
    var story: String
    var back: Grade
    var front: Grade
    var light: LightSpec
    var glow: Double?
    var mist: Double?
    var grain: Double?
    /// Low and high sky colours.
    var sky: [String]?
    /// Replaces the background with a studio backdrop running between two colours.
    var backdrop: [String]?
}

nonisolated struct LightSpec: Codable, Hashable, Sendable {
    /// Where the light comes from: x right, y up, z toward the camera.
    var dir: [Double]
    var color: String
    var power: Double
    var soft: Double
    var rim: Double?
    var dim: Double?
    var side: Double?
    var pattern: Int?
}

// MARK: - Files

nonisolated struct ToolsFile: Codable, Sendable { var version: Int; var groups: [ToolGroup] }
nonisolated struct LooksFile: Codable, Sendable { var version: Int; var looks: [Look]; var cameras: [Look]; var scenes: [SceneSpec] }
nonisolated struct TemplatesFile: Codable, Sendable { var version: Int; var templates: [TemplateSpec] }
nonisolated private struct VersionOnly: Decodable { var version: Int }

nonisolated enum ContentFiles {
    static let names = ["tools", "looks", "templates", "onboarding", "whatsnew"]
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Content", directoryHint: .isDirectory) }

    /// The downloaded file wins when it is newer than the built-in one and still decodes.
    static func decode<T: Decodable>(_ name: String) -> T {
        let builtIn = try! Data(contentsOf: Bundle.main.url(forResource: name, withExtension: "json")!)
        if let data = try? Data(contentsOf: folder.appending(path: "\(name).json")),
           let new = try? JSONDecoder().decode(VersionOnly.self, from: data).version,
           let old = try? JSONDecoder().decode(VersionOnly.self, from: builtIn).version, new > old,
           let value = try? JSONDecoder().decode(T.self, from: data) {
            return value
        }
        return try! JSONDecoder().decode(T.self, from: builtIn)
    }

    /// Fetches newer copies in the background. Nothing on screen changes until the next launch.
    @concurrent static func refresh(from base: URL, session: URLSession = .shared) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names {
            guard let (data, response) = try? await session.data(from: base.appending(path: "\(name).json")),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? JSONDecoder().decode(VersionOnly.self, from: data)) != nil else { continue }
            try? data.write(to: folder.appending(path: "\(name).json"), options: .atomic)
        }
    }
}
