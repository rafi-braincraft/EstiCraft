import AVFoundation
import CoreImage
import Foundation

/// A video made of clips and photos.
nonisolated struct MontageDocument: Codable, Hashable, Sendable {
    /// One after another, all at once in rows, or all at once as a photobooth strip.
    nonisolated enum Layout: String, Codable, CaseIterable, Sendable { case sequence, stack, booth }

    var title = "Video"
    var layout = Layout.sequence
    /// Width divided by height.
    var ratio = 9.0 / 16
    var clips: [Clip] = []
    var music: Music?
    var texts: [TextLayer] = []
    var background = "#F6F4EF"

    /// Clips that play together end with the shortest one, so no cell is ever empty.
    var duration: Double { layout == .sequence ? clips.reduce(0) { $0 + $1.duration } : clips.map(\.duration).min() ?? 0 }

    func start(of id: UUID) -> Double {
        guard layout == .sequence, let i = clips.firstIndex(where: { $0.id == id }) else { return 0 }
        return clips[..<i].reduce(0) { $0 + $1.duration }
    }

    func clip(at time: Double) -> Clip? {
        guard layout == .sequence else { return clips.first }
        var t = 0.0
        for c in clips { t += c.duration; if time < t - 0.0005 { return c } }
        return clips.last
    }

    func size(short: Int) -> CGSize {
        let s = Double(short), even = { (v: Double) in (v / 2).rounded() * 2 }
        return ratio < 1 ? CGSize(width: even(s), height: even(s / ratio)) : CGSize(width: even(s * ratio), height: even(s))
    }

    /// Unit rectangles, top-left origin, one per clip that is on screen at the same time.
    var cells: [CGRect] {
        let n = CGFloat(max(clips.count, 1))
        switch layout {
        case .sequence: return [CGRect(x: 0, y: 0, width: 1, height: 1)]
        case .stack:
            let gap = 0.006
            return clips.indices.map { CGRect(x: 0, y: (1 + gap) / n * CGFloat($0), width: 1, height: (1 + gap) / n - gap) }
        case .booth:
            let side = 0.09, top = side * ratio, gap = top * 0.55, foot = 0.10, h = (1 - top - foot - gap * (n - 1)) / n
            return clips.indices.map { CGRect(x: side, y: top + (h + gap) * CGFloat($0), width: 1 - side * 2, height: h) }
        }
    }

    func proItems() -> [String] {
        var names = clips.flatMap { $0.recipe.proItems() }
        if texts.contains(where: { Fonts.style($0.font).pro }) { names.append("Pro font") }
        return names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    mutating func removeProItems() {
        for i in clips.indices { clips[i].recipe.removeProItems() }
        for i in texts.indices where Fonts.style(texts[i].font).pro { texts[i].font = Fonts.all[0].id }
    }

    /// Cuts the clip under the playhead in two. Returns false when the cut would leave a sliver.
    mutating func split(at time: Double) -> Bool {
        guard layout == .sequence, let clip = clip(at: time), let i = clips.firstIndex(of: clip) else { return false }
        let into = (time - start(of: clip.id)) * clip.speed
        guard into > 0.15, clip.length - into > 0.15 else { return false }
        var second = clip
        second.id = UUID(); second.length = clip.length - into
        if clip.kind == .video { second.start = clip.start + into }
        clips[i].length = into
        clips.insert(second, at: i + 1)
        return true
    }
}

nonisolated struct Clip: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable { case video, photo }

    var id = UUID()
    var kind = Kind.video
    var file = ""
    /// First second used and seconds used, measured in the source file.
    var start = 0.0
    var length = 3.0
    /// Full length of the source file.
    var natural = 0.0
    var speed = 1.0
    var volume = 1.0
    var motion = Motion.push
    var recipe = EditRecipe()

    var duration: Double { max(length / speed, 0.1) }
}

nonisolated struct Music: Codable, Hashable, Sendable {
    var file: String
    var title: String
    var volume = 0.8
    /// Second of the track to begin with.
    var start = 0.0
}

/// How a still photo moves while it is on screen.
nonisolated enum Motion: String, Codable, CaseIterable, Identifiable, Sendable {
    case still, push, pull, left, right, up, depth
    var id: String { rawValue }
    var title: String { ["still": "Still", "push": "Push in", "pull": "Pull out", "left": "Pan left", "right": "Pan right", "up": "Tilt up", "depth": "Depth"][rawValue]! }

    /// Zoom and shift at a point between 0 and 1. The shift is a share of the hidden margin.
    func pose(_ p: Double) -> (zoom: Double, x: Double, y: Double) {
        let t = p * p * (3 - 2 * p) * 0.35 + p * 0.65
        switch self {
        case .still: return (1, 0, 0)
        case .push: return (1 + 0.14 * t, 0, 0)
        case .pull: return (1.14 - 0.14 * t, 0, 0)
        case .left: return (1.14, 0.9 - 1.8 * t, 0)
        case .right: return (1.14, 1.8 * t - 0.9, 0)
        case .up: return (1.14, 0, 0.9 - 1.8 * t)
        case .depth: return (1 + 0.03 * t, 0, 0)
        }
    }
}

nonisolated extension MontageDocument {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&title, .title); c.fill(&layout, .layout); c.fill(&ratio, .ratio); c.fill(&clips, .clips); c.fill(&music, .music); c.fill(&texts, .texts); c.fill(&background, .background)
    }
}

nonisolated extension Clip {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.fill(&id, .id); c.fill(&kind, .kind); c.fill(&file, .file); c.fill(&start, .start); c.fill(&length, .length); c.fill(&natural, .natural)
        c.fill(&speed, .speed); c.fill(&volume, .volume); c.fill(&motion, .motion); c.fill(&recipe, .recipe)
    }
}

// MARK: - Composition

/// The document as the compositor sees it. Colour changes land here and show up on the next frame,
/// without rebuilding the timeline.
nonisolated final class LiveMontage: Sendable {
    let box: Locked<MontageDocument>
    init(_ document: MontageDocument) { box = Locked(document) }
}

nonisolated struct BuiltMontage: @unchecked Sendable {
    var composition: AVMutableComposition
    var video: AVMutableVideoComposition
    var audio: AVMutableAudioMix
    var live: LiveMontage
}

nonisolated enum MontageBuilder {
    enum Problem: LocalizedError {
        case empty, unreadable(String)
        var errorDescription: String? {
            switch self {
            case .empty: "Add at least one clip first."
            case .unreadable: "One of the clips could not be read. Replace it and try again."
            }
        }
    }

    /// `short` is the short side in pixels. Previews use a small one, exports the size that was asked for.
    @concurrent static func build(_ doc: MontageDocument, folder: URL, short: Int, frameRate: Int = 30) async throws -> BuiltMontage {
        guard !doc.clips.isEmpty else { throw Problem.empty }
        let composition = AVMutableComposition(), size = doc.size(short: short), total = doc.duration, live = LiveMontage(doc), cells = doc.cells
        let blank = AVURLAsset(url: try await Blank.url()), blankTrack = try await blank.loadTracks(withMediaType: .video)[0]
        var cursor = 0.0, instructions: [MontageInstruction] = [], together: [MontageCell] = [], mix: [AVMutableAudioMixInputParameters] = []
        // Neighbouring clips sit on alternating tracks so that sources of different sizes never share one.
        var videoTracks: [AVMutableCompositionTrack] = []

        for (i, clip) in doc.clips.enumerated() {
            let sequence = doc.layout == .sequence, slot = sequence ? i % 2 : i
            while videoTracks.count <= slot { videoTracks.append(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!) }
            let track = videoTracks[slot], at = time(sequence ? cursor : 0), shown = sequence ? clip.duration : total
            var cell = MontageCell(clipID: clip.id, trackID: track.trackID, rect: cells[sequence ? 0 : i], start: sequence ? cursor : 0, length: shown)
            let url = folder.appending(path: clip.file)
            switch clip.kind {
            case .photo:
                guard let cg = PhotoFile.decode(url, maxPixel: max(size.width, size.height) * 1.15) else { throw Problem.unreadable(clip.file) }
                cell.still = CIImage(cgImage: cg)
                if clip.motion == .depth { cell.subject = await Analysis.findSubject(cg) }
                try insert(blankTrack, CMTimeRange(start: .zero, duration: time(1)), into: track, at: at, lasting: time(shown))
            case .video:
                let asset = AVURLAsset(url: url)
                guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw Problem.unreadable(clip.file) }
                cell.transform = try await source.load(.preferredTransform)
                let available = try await source.load(.timeRange), range = CMTimeRange(start: time(clip.start), duration: time(shown * clip.speed)).intersection(available)
                guard range.duration.seconds > 0.02 else { throw Problem.unreadable(clip.file) }
                try insert(source, range, into: track, at: at, lasting: time(shown))
                if clip.volume > 0, let sound = try await asset.loadTracks(withMediaType: .audio).first, let lane = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? insert(sound, range, into: lane, at: at, lasting: time(shown))
                    let level = AVMutableAudioMixInputParameters(track: lane)
                    level.audioTimePitchAlgorithm = .spectral
                    level.setVolume(Float(clip.volume), at: .zero); mix.append(level)
                }
            }
            if sequence {
                instructions.append(MontageInstruction([cell], from: at, to: time(cursor + shown), live: live)); cursor += shown
            } else { together.append(cell) }
        }
        if !together.isEmpty { instructions = [MontageInstruction(together, from: .zero, to: time(total), live: live)] }

        if let music = doc.music, let sound = try? await AVURLAsset(url: folder.appending(path: music.file)).loadTracks(withMediaType: .audio).first,
           let lane = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let length = try await sound.load(.timeRange).duration.seconds
            var at = 0.0, from = min(music.start, max(length - 1, 0))
            while at < total - 0.01, length - from > 0.05 {
                let take = min(length - from, total - at)
                try lane.insertTimeRange(CMTimeRange(start: time(from), duration: time(take)), of: sound, at: time(at))
                at += take; from = 0
            }
            let level = AVMutableAudioMixInputParameters(track: lane), fade = min(1.2, total / 3)
            level.setVolumeRamp(fromStartVolume: Float(music.volume), toEndVolume: Float(music.volume), timeRange: CMTimeRange(start: .zero, duration: time(total - fade)))
            level.setVolumeRamp(fromStartVolume: Float(music.volume), toEndVolume: 0, timeRange: CMTimeRange(start: time(total - fade), duration: time(fade)))
            mix.append(level)
        }

        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = MontageCompositor.self
        video.renderSize = size; video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate)); video.instructions = instructions
        // iPhone HDR clips are converted to standard range, so colours match the photos beside them.
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let audio = AVMutableAudioMix()
        audio.inputParameters = mix
        return BuiltMontage(composition: composition, video: video, audio: audio, live: live)
    }

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60_000) }

    private static func insert(_ source: AVAssetTrack, _ range: CMTimeRange, into track: AVMutableCompositionTrack, at: CMTime, lasting: CMTime) throws {
        try track.insertTimeRange(range, of: source, at: at)
        if range.duration != lasting { track.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: lasting) }
    }

    @concurrent static func export(_ doc: MontageDocument, folder: URL, short: Int, frameRate: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let built = try await build(doc, folder: folder, short: short, frameRate: frameRate)
        guard let session = AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetHEVCHighestQuality) else { throw Problem.empty }
        session.videoComposition = built.video; session.audioMix = built.audio; session.shouldOptimizeForNetworkUse = true
        let url = Files.temporary("mp4").deletingLastPathComponent().appending(path: "EstiCraft-\(UUID().uuidString.prefix(8)).mp4")
        nonisolated(unsafe) let work = session
        let ticker = Task { while !Task.isCancelled { progress(Double(work.progress)); try? await Task.sleep(for: .milliseconds(150)) } }
        defer { ticker.cancel() }
        try await withTaskCancellationHandler {
            if #available(iOS 18, *) { try await work.export(to: url, as: .mp4) } else {
                work.outputURL = url; work.outputFileType = .mp4
                await work.export()
                if let error = work.error { throw error }
            }
        } onCancel: { work.cancelExport() }
        try Task.checkCancellation()
        return url
    }
}

// MARK: - Drawing

nonisolated struct MontageCell: @unchecked Sendable {
    var clipID: UUID
    var trackID: CMPersistentTrackID
    var rect: CGRect
    var start: Double
    var length: Double
    var transform = CGAffineTransform.identity
    var still: CIImage?
    var subject: CIImage?
}

nonisolated final class MontageInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let cells: [MontageCell]
    let live: LiveMontage

    init(_ cells: [MontageCell], from: CMTime, to: CMTime, live: LiveMontage) {
        self.cells = cells; self.live = live
        timeRange = CMTimeRange(start: from, end: to)
        requiredSourceTrackIDs = cells.map { NSNumber(value: $0.trackID) }
    }

    func picture(at time: Double, size: CGSize, frame: (CMPersistentTrackID) -> CIImage?) -> CIImage {
        let doc = live.box.withLock { $0 }, whole = CGRect(origin: .zero, size: size)
        var out = CIImage(color: RGB(doc.background).ci).cropped(to: whole)
        for cell in cells {
            guard let clip = doc.clips.first(where: { $0.id == cell.clipID }), let raw = cell.still ?? frame(cell.trackID) else { continue }
            let x0 = (cell.rect.minX * size.width).rounded(), x1 = (cell.rect.maxX * size.width).rounded(), y0 = ((1 - cell.rect.maxY) * size.height).rounded(), y1 = ((1 - cell.rect.minY) * size.height).rounded()
            let box = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), local = time - cell.start, p = min(max(local / max(cell.length, 0.01), 0), 1)
            var img: CIImage
            if cell.still != nil {
                img = Self.fill(raw, box.size, clip.motion.pose(p))
                if clip.motion == .depth, let subject = cell.subject {
                    // The subject grows faster than what is behind it, which reads as depth and never opens a gap.
                    let near = (1 + 0.11 * p, 0.0, 0.0)
                    img = Kernel.blend.apply(extent: img.extent, arguments: [Self.fill(raw, box.size, near), img, Self.fill(subject.placed(in: raw.extent), box.size, near), 1.0])!
                }
            } else {
                // Track transforms count from the top left; Core Image counts from the bottom left.
                let h = raw.extent.height, flip = CGAffineTransform(scaleX: 1, y: -1)
                let turned = raw.transformed(by: CGAffineTransform(translationX: 0, y: -h).concatenating(flip).concatenating(cell.transform).concatenating(flip))
                img = Self.fill(turned.transformed(by: .init(translationX: -turned.extent.minX, y: -turned.extent.minY)), box.size, (1, 0, 0))
            }
            img = Renderer.render(RenderSource(image: img, time: time, isVideo: true), clip.recipe.forVideo)
            if img.extent.size != box.size { img = Self.fit(img, box.size, RGB(doc.background)) }
            out = img.transformed(by: .init(translationX: box.minX, y: box.minY)).composited(over: out)
        }
        if !doc.texts.isEmpty {
            var words = EditRecipe()
            words.texts = doc.texts
            out = Renderer.render(RenderSource(image: out.cropped(to: whole), isVideo: true), words.forVideo)
        }
        return out.cropped(to: whole)
    }

    static func fill(_ image: CIImage, _ size: CGSize, _ pose: (zoom: Double, x: Double, y: Double)) -> CIImage {
        let k = max(size.width / image.extent.width, size.height / image.extent.height) * pose.zoom
        let w = image.extent.width * k, h = image.extent.height * k
        return image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY)).transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true)
            .transformed(by: .init(translationX: (size.width - w) / 2 * (1 - pose.x), y: (size.height - h) / 2 * (1 - pose.y))).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// A border makes the frame larger. Shrink it back so the whole border stays in view.
    private static func fit(_ image: CIImage, _ size: CGSize, _ back: RGB) -> CIImage {
        let k = min(size.width / image.extent.width, size.height / image.extent.height), box = CGRect(origin: .zero, size: size)
        return image.transformed(by: .init(scaleX: k, y: k)).transformed(by: .init(translationX: (size.width - image.extent.width * k) / 2, y: (size.height - image.extent.height * k) / 2))
            .composited(over: CIImage(color: back.ci)).cropped(to: box)
    }
}

nonisolated final class MontageCompositor: NSObject, AVVideoCompositing {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    private static let video = CGColorSpace(name: CGColorSpace.itur_709)!

    func renderContextChanged(_ context: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool {
            guard let instruction = request.videoCompositionInstruction as? MontageInstruction, let out = request.renderContext.newPixelBuffer() else {
                request.finish(with: MontageBuilder.Problem.empty); return
            }
            let size = request.renderContext.size
            let picture = instruction.picture(at: request.compositionTime.seconds, size: size) { id in request.sourceFrame(byTrackID: id).map { CIImage(cvPixelBuffer: $0) } }
            Renderer.videoContext.render(picture, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.video)
            request.finish(withComposedVideoFrame: out)
        }
    }
}

// MARK: - Files

/// One second of nothing. Photos have no frames of their own, so this keeps time for them.
nonisolated enum Blank {
    @concurrent static func url() async throws -> URL {
        let url = URL.cachesDirectory.appending(path: "blank-1.mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let made = Files.temporary("mov")
        try await VideoFile.write(to: made, size: CGSize(width: 64, height: 64), frames: 30) { _ in CIImage(color: .black) }
        // Another build may have finished first; either copy will do.
        try? FileManager.default.moveItem(at: made, to: url)
        return url
    }
}

nonisolated enum VideoFile {
    enum Problem: Error { case failed }

    /// Writes a silent movie at 30 frames a second.
    @concurrent static func write(to url: URL, size: CGSize, frames: Int, transform: CGAffineTransform = .identity, draw: @Sendable (Int) -> CIImage) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Problem.failed }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(4)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            guard let buffer else { throw Problem.failed }
            Renderer.videoContext.render(draw(i), to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: Renderer.srgb)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Problem.failed }
    }

    /// Upright size and length.
    @concurrent static func info(_ url: URL) async -> (size: CGSize, seconds: Double)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let (natural, turn) = try? await track.load(.naturalSize, .preferredTransform), let length = try? await asset.load(.duration).seconds else { return nil }
        let r = CGRect(origin: .zero, size: natural).applying(turn)
        return (CGSize(width: abs(r.width), height: abs(r.height)), length)
    }

    @concurrent static func frames(_ url: URL, at times: [Double], maxSide: CGFloat) async -> [CGImage] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: maxSide, height: maxSide)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600); g.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
        var out: [CGImage] = []
        for t in times { if let image = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image { out.append(image) } }
        return out
    }
}
