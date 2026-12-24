import AVFoundation
import SwiftUI

/// Plays the document. Colour and text changes reach the next frame at once; anything that moves
/// the timeline rebuilds it.
@Observable final class MontagePlayer {
    let player = AVPlayer()
    private(set) var time = 0.0
    private(set) var playing = false
    private(set) var building = false
    var problem: String?
    @ObservationIgnored private var built: BuiltMontage?
    @ObservationIgnored private var skeleton: MontageDocument?
    @ObservationIgnored private var duration = 0.0
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var wanted: Double?

    init() {
        player.actionAtItemEnd = .pause
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.time = min(t.seconds, self.duration)
                if self.time >= self.duration - 0.02 { self.pause(); self.seek(0) }
            }
        }
    }

    func stop() {
        pause()
        if let ticker { player.removeTimeObserver(ticker) }
        ticker = nil; player.replaceCurrentItem(with: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func toggle() {
        guard player.currentItem != nil else { return }
        if playing { pause() } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback); try? AVAudioSession.sharedInstance().setActive(true)
            playing = true; player.play()
        }
    }

    func pause() { playing = false; player.pause() }

    /// Seeks as fast as frames can be drawn and always ends on the last request.
    func seek(_ seconds: Double) {
        time = min(max(seconds, 0), max(duration, 0)); wanted = min(time, max(duration - 0.02, 0))
        guard !seeking else { return }
        chase()
    }

    private func chase() {
        guard let to = wanted else { seeking = false; return }
        wanted = nil; seeking = true
        player.seek(to: MontageBuilder.time(to), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in Task { @MainActor [weak self] in self?.chase() } }
    }

    func show(_ doc: MontageDocument, folder: URL) async {
        let bones = Self.skeleton(doc)
        if bones == skeleton, let built {
            built.live.box.withLock { $0 = doc }
            if !playing { player.currentItem?.videoComposition = built.video.copy() as? AVVideoComposition }
            return
        }
        guard !doc.clips.isEmpty else { skeleton = bones; built = nil; duration = 0; time = 0; player.replaceCurrentItem(with: nil); return }
        // A drag sends many changes. Wait for a short rest before rebuilding.
        if skeleton != nil { try? await Task.sleep(for: .milliseconds(180)) }
        guard !Task.isCancelled else { return }
        building = true; defer { building = false }
        do {
            let new = try await MontageBuilder.build(doc, folder: folder, short: 720)
            guard !Task.isCancelled else { return }
            pause()
            let item = AVPlayerItem(asset: new.composition)
            item.videoComposition = new.video; item.audioMix = new.audio
            built = new; skeleton = bones; duration = doc.duration
            player.replaceCurrentItem(with: item)
            seek(min(time, duration))
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    /// What decides the timeline, without what only decides colour.
    private static func skeleton(_ doc: MontageDocument) -> MontageDocument {
        var d = doc
        d.title = ""; d.texts = []; d.background = ""
        for i in d.clips.indices { d.clips[i].recipe = EditRecipe(); if d.clips[i].motion != .depth { d.clips[i].motion = .still } }
        return d
    }

    /// The frame on screen, for the look editor, the cover and freezing.
    func frame(at seconds: Double, maxSide: CGFloat) async -> CGImage? {
        guard let built else { return nil }
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.video; g.maximumSize = CGSize(width: maxSide, height: maxSide)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: MontageBuilder.time(min(seconds, max(duration - 0.05, 0)))).image
    }
}

struct PlayerView: UIViewRepresentable {
    let player: AVPlayer

    final class Screen: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }

    func makeUIView(context: Context) -> Screen {
        let v = Screen()
        (v.layer as? AVPlayerLayer)?.player = player; (v.layer as? AVPlayerLayer)?.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ view: Screen, context: Context) {}
}

/// Small pictures for the timeline, twelve across each source file.
@Observable final class ClipFrames {
    static let count = 12
    private(set) var images: [String: [UIImage]] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func load(_ clips: [Clip], folder: URL) async {
        for clip in clips where !asked.contains(clip.file) {
            asked.insert(clip.file)
            let url = folder.appending(path: clip.file)
            if clip.kind == .photo {
                if let cg = await Self.photo(url) { images[clip.file] = [UIImage(cgImage: cg)] }
            } else {
                images[clip.file] = await VideoFile.frames(url, at: (0..<Self.count).map { (Double($0) + 0.5) / Double(Self.count) * clip.natural }, maxSide: 180).map { UIImage(cgImage: $0) }
            }
        }
    }

    @concurrent nonisolated private static func photo(_ url: URL) async -> CGImage? { PhotoFile.decode(url, maxPixel: 240) }

    func image(_ clip: Clip, at seconds: Double) -> UIImage? {
        guard let all = images[clip.file], !all.isEmpty else { return nil }
        return all[min(max(Int(seconds / max(clip.natural, 0.01) * Double(all.count)), 0), all.count - 1)]
    }
}
