import CoreImage
import SwiftUI
import Vision

/// Finds the photos worth keeping. Everything runs on the phone.
nonisolated struct Shot: Identifiable, Sendable {
    let id = UUID()
    var media: PickedMedia
    var image: UIImage
    var score: Double
    /// One plain reason, taken from what was measured.
    var note: String
    /// Photos of the same moment share a number.
    var group = 0
    var best = false
}

nonisolated enum BestShots {
    private struct Measure { var look: Double?; var face: Double?; var sharp: Double; var light: Double; var print: VNFeaturePrintObservation? }

    @concurrent static func rank(_ media: [PickedMedia], progress: @escaping @Sendable (Int) -> Void) async -> [Shot] {
        var shots: [Shot] = [], measures: [Measure] = []
        for (i, m) in media.enumerated() {
            guard !Task.isCancelled else { return [] }
            if let cg = PhotoFile.decode(m.url, maxPixel: 720) {
                let v = measure(cg)
                shots.append(Shot(media: m, image: UIImage(cgImage: cg), score: score(v), note: note(v))); measures.append(v)
            }
            progress(i + 1)
        }
        // Each photo joins the first group it resembles. The best of a group is kept.
        var leaders: [Int] = []
        for i in shots.indices {
            let home = leaders.firstIndex { leader in
                var d: Float = 10
                guard let a = measures[i].print, let b = measures[leader].print, (try? a.computeDistance(&d, to: b)) != nil else { return false }
                return d < 0.5
            }
            if let home { shots[i].group = home } else { shots[i].group = leaders.count; leaders.append(i) }
        }
        for g in leaders.indices {
            let members = shots.indices.filter { shots[$0].group == g }
            guard let top = members.max(by: { shots[$0].score < shots[$1].score }) else { continue }
            shots[top].best = shots[top].score > 0.28
            if members.count > 1 { shots[top].note = "Best of \(members.count) alike" }
        }
        return shots
    }

    private static func measure(_ cg: CGImage) -> Measure {
        let handler = VNImageRequestHandler(cgImage: cg)
        var m = Measure(look: nil, face: nil, sharp: 0, light: 0, print: nil)
        let face = VNDetectFaceCaptureQualityRequest(), print = VNGenerateImageFeaturePrintRequest()
        for r in [face, print] as [VNRequest] { r.preferCPUOnSimulator(); try? handler.perform([r]) }
        // A group photo is only as good as its worst face.
        m.face = face.results?.compactMap { $0.faceCaptureQuality.map(Double.init) }.min()
        m.print = print.results?.first
        if #available(iOS 18, *) {
            let r = VNCalculateImageAestheticsScoresRequest()
            r.preferCPUOnSimulator()
            if (try? handler.perform([r])) != nil, let o = r.results?.first { m.look = Double(o.isUtility ? min(o.overallScore, -0.2) : o.overallScore) }
        }
        (m.sharp, m.light) = pixels(cg)
        return m
    }

    /// Edge strength in the sharpest part of the frame, and how much of it is neither black nor blown out.
    private static func pixels(_ cg: CGImage) -> (Double, Double) {
        let w = 256, h = max(16, 256 * cg.height / max(cg.width, 1))
        var g = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &g, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return (0, 0) }
        ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var tiles = [Double](repeating: 0, count: 64), lost = 0
        for y in 1..<h - 1 { for x in 1..<w - 1 {
            let i = y * w + x, v = Int(g[i])
            let edge = abs(4 * v - Int(g[i - 1]) - Int(g[i + 1]) - Int(g[i - w]) - Int(g[i + w]))
            tiles[y * 8 / h * 8 + x * 8 / w] += Double(edge)
            if v < 8 || v > 249 { lost += 1 }
        } }
        let per = Double(w * h) / 64, sharp = tiles.sorted(by: >).prefix(12).reduce(0, +) / 12 / per
        return (min(sharp / 40, 1), 1 - Double(lost) / Double(w * h))
    }

    private static func score(_ m: Measure) -> Double {
        let base = m.look.map { ($0 + 1) / 2 } ?? 0.5
        return base * 0.45 + (m.face ?? base) * 0.2 + m.sharp * 0.25 + m.light * 0.1
    }

    private static func note(_ m: Measure) -> String {
        if m.light < 0.55 { return "Much of it is too dark or too bright" }
        if m.sharp < 0.10 { return "Soft focus" }
        if let f = m.face { return f > 0.45 ? "Good face" : "Face could be clearer" }
        if let l = m.look { return l > 0.3 ? "Strong picture" : l < -0.1 ? "More note than picture" : "Clean and sharp" }
        return "Clean and sharp"
    }
}

struct BestShotsView: View {
    let media: [PickedMedia]
    let add: ([PickedMedia]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shots: [Shot] = []
    @State private var done = 0
    @State private var keep: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Best shots").font(Theme.display(.title2)); Spacer(); Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).tint(.primary).hitArea() }.padding(.horizontal, 20).padding(.top, 14)
            if shots.isEmpty {
                VStack(spacing: 14) { ProgressView(value: Double(done), total: Double(max(media.count, 1))); Text("Looking at \(min(done + 1, media.count)) of \(media.count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }.padding(40).frame(maxHeight: .infinity)
            } else {
                Text("The keepers are circled. Tap to change your mind.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 8)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                        ForEach(shots) { s in
                            let on = keep.contains(s.id)
                            Button { if on { keep.remove(s.id) } else { keep.insert(s.id) } } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Filled(image: s.image).aspectRatio(0.8, contentMode: .fit).opacity(on ? 1 : 0.45).circled(on, seed: Double(s.group), width: 3.5)
                                    Text(s.note).font(.caption2).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain).zIndex(on ? 1 : 0).accessibilityLabel("Photo, \(s.note)").accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                Button("Add \(keep.count) to Studio") { add(shots.filter { keep.contains($0.id) }.map(\.media)) }.buttonStyle(.primary).disabled(keep.isEmpty).padding(20)
            }
        }
        .background(Theme.paper).interactiveDismissDisabled(shots.isEmpty)
        .task {
            guard shots.isEmpty else { return }
            let ranked = await BestShots.rank(media) { n in Task { @MainActor in done = n } }
            // Same moment together, strongest moment first.
            let top = Dictionary(grouping: ranked, by: \.group).mapValues { $0.map(\.score).max() ?? 0 }
            shots = ranked.sorted { ($0.group == $1.group ? $0.score > $1.score : top[$0.group]! != top[$1.group]! ? top[$0.group]! > top[$1.group]! : $0.group < $1.group) }
            keep = Set(shots.filter(\.best).map(\.id))
        }
    }
}
