import StoreKit
import SwiftUI

struct SaveOptions: Equatable {
    var format = PhotoFormat.heic
    /// Longest side of a photo. Zero keeps the original size.
    var maxSide = 0
    /// Short side of a video, and its frame rate.
    var videoSide = 1080
    var frameRate = 30
}

/// What an editor hands over to be saved.
struct SaveRequest: Identifiable {
    enum Kind { case photo, pages, video }
    let id = UUID()
    var kind: Kind
    var count = 1
    var proItems: [String]
    var removePro: () -> Void
    var make: (SaveOptions, SaveProgress) async throws -> [URL]
    var saved: () -> Void
}

/// Size and format first, then save or share. People without Pro see exactly which items need it.
struct SaveSheet: View {
    let request: SaveRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @Environment(Prefs.self) private var prefs
    @Environment(Store.self) private var store
    @State private var removed = false
    @State private var progress = SaveProgress()
    @State private var work: Task<Void, Never>?
    @State private var problem: String?
    @State private var done = false
    @State private var sharing: [URL]?
    /// The app left the screen while a file was being made.
    @State private var interrupted = false

    private var options: SaveOptions { SaveOptions(format: prefs.format, maxSide: prefs.maxSide, videoSide: prefs.videoSide, frameRate: prefs.frameRate) }

    var body: some View {
        if !store.isPro && !removed && !request.proItems.isEmpty {
            PaywallView(items: request.proItems, saveWithout: { request.removePro(); removed = true })
        } else {
            sheet.presentationDetents([.height(request.kind == .video ? 380 : 360)]).presentationDragIndicator(.visible).interactiveDismissDisabled(work != nil)
        }
    }

    private var sheet: some View {
        @Bindable var prefs = prefs
        return VStack(alignment: .leading, spacing: 18) {
            Text(done ? "Saved to Photos" : request.count > 1 ? "Save \(request.count) pictures" : request.kind == .video ? "Save video" : "Save photo").font(Theme.display(.title2))
            if work != nil {
                Spacer()
                ProgressView(value: request.kind == .video || request.count > 1 ? progress.value : nil) { Text(request.kind == .video ? "Making your video. Keep EstiCraft open." : "Rendering at full quality") }
                Button("Cancel") { work?.cancel(); work = nil }.buttonStyle(.quiet)
                Spacer()
            } else if done {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.primary).accessibilityIdentifier("save-done")
                Button("Share", systemImage: "square.and.arrow.up") { run(share: true) }.buttonStyle(.quiet)
            } else {
                VStack(spacing: 14) {
                    if request.kind == .video {
                        row("Quality") { Picker("Quality", selection: $prefs.videoSide) { Text("Full HD").tag(1080); Text("4K").tag(2160) } }
                        row("Frames per second") { Picker("Frames per second", selection: $prefs.frameRate) { Text("30").tag(30); Text("60").tag(60) } }
                    } else {
                        row("Format") { Picker("Format", selection: $prefs.format) { ForEach(PhotoFormat.allCases) { Text($0.title).tag($0) } } }
                        if request.kind == .photo { row("Size") { Picker("Size", selection: $prefs.maxSide) { Text("Full").tag(0); Text("4K").tag(4096); Text("2K").tag(2048) } } }
                    }
                }
                Spacer(minLength: 0)
                Button("Save to Photos") { run(share: false) }.buttonStyle(.primary).accessibilityIdentifier("save-photos")
                Button("Share", systemImage: "square.and.arrow.up") { run(share: true) }.buttonStyle(.quiet).accessibilityIdentifier("share")
            }
        }
        .padding(24).frame(maxHeight: .infinity, alignment: .top).background(Theme.panel).preferredColorScheme(.dark)
        .errorAlert($problem).sensoryFeedback(.success, trigger: done) { $1 }
        .sheet(isPresented: Binding { sharing != nil } set: { if !$0 { sharing = nil } }) { if let sharing { ShareSheet(items: sharing).presentationDetents([.medium, .large]) } }
        .onChange(of: phase) { if $1 != .active { interrupted = true } }
        .onDisappear { work?.cancel() }
    }

    private func row(_ title: String, @ViewBuilder _ picker: () -> some View) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); picker().pickerStyle(.segmented).frame(maxWidth: 190) }.font(.subheadline)
    }

    private func run(share: Bool) {
        progress.value = 0
        work = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false; work = nil }
            do {
                let files = try await files()
                try Task.checkCancellation()
                if share { sharing = files } else {
                    try await PhotoLibrary.add(files, video: request.kind == .video)
                    request.saved(); prefs.savedCount += 1; done = true
                    await askForReview()
                }
            } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    /// iOS stops the GPU when the app leaves the screen. Wait for it to come back and start again.
    private func files() async throws -> [URL] {
        while true {
            interrupted = false
            do { return try await request.make(options, progress) } catch {
                guard interrupted, !Task.isCancelled else { throw error }
                while UIApplication.shared.applicationState != .active { try await Task.sleep(for: .milliseconds(400)) }
                progress.value = 0
            }
        }
    }

    /// Asked once per version, and only after the app has proved useful.
    private func askForReview() async {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        guard prefs.savedCount >= 4, prefs.ratedVersion != version else { return }
        prefs.ratedVersion = version
        try? await Task.sleep(for: .seconds(1.2))
        requestReview()
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
