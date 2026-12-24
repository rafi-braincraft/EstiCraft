import SwiftUI

/// Answers and settings. They stay on the phone.
@Observable final class Prefs {
    private let store: UserDefaults

    var onboarded: Bool { didSet { store.set(onboarded, forKey: "onboarded") } }
    var taste: String? { didSet { store.set(taste, forKey: "taste") } }
    /// Question id → chosen answer ids.
    var answers: [String: [String]] { didSet { store.set(answers, forKey: "answers") } }
    var seenNews: Int { didSet { store.set(seenNews, forKey: "seenNews") } }
    var format: PhotoFormat { didSet { store.set(format.rawValue, forKey: "format") } }
    /// Longest side of saved photos. Zero keeps the original size.
    var maxSide: Int { didSet { store.set(maxSide, forKey: "maxSide") } }
    var videoSide: Int { didSet { store.set(videoSide, forKey: "videoSide") } }
    var frameRate: Int { didSet { store.set(frameRate, forKey: "frameRate") } }
    var savedCount: Int { didSet { store.set(savedCount, forKey: "savedCount") } }
    var ratedVersion: String? { didSet { store.set(ratedVersion, forKey: "ratedVersion") } }

    init() {
        let s = Self.defaults()
        store = s
        onboarded = s.bool(forKey: "onboarded"); taste = s.string(forKey: "taste")
        answers = s.dictionary(forKey: "answers") as? [String: [String]] ?? [:]
        seenNews = s.integer(forKey: "seenNews")
        format = s.string(forKey: "format").flatMap(PhotoFormat.init) ?? .heic
        maxSide = s.integer(forKey: "maxSide")
        videoSide = s.object(forKey: "videoSide") as? Int ?? 1080; frameRate = s.object(forKey: "frameRate") as? Int ?? 30
        savedCount = s.integer(forKey: "savedCount"); ratedVersion = s.string(forKey: "ratedVersion")
    }

    /// `-inMemory` runs get their own empty settings, so a test neither sees nor changes the real ones.
    private static func defaults() -> UserDefaults {
        guard ProcessInfo.processInfo.arguments.contains("-inMemory"), let own = UserDefaults(suiteName: "UITest") else { return .standard }
        own.removePersistentDomain(forName: "UITest")
        return own
    }

    /// Looks that fit the person's taste come first; the rest keep their order.
    func ranked(_ looks: [Look]) -> [Look] {
        guard let taste else { return looks }
        return looks.filter { $0.tastes?.contains(taste) == true } + looks.filter { $0.tastes?.contains(taste) != true }
    }
}
