import StoreKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @Environment(Prefs.self) private var prefs
    @Environment(Store.self) private var store
    @State private var paying = false
    @State private var managing = false
    @State private var quiz = false
    @State private var news = false
    @State private var used: Int64?

    var body: some View {
        @Bindable var prefs = prefs
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    if store.isPro {
                        LabeledContent("EstiCraft Pro", value: "Active")
                        Button("Manage subscription") { managing = true }
                    } else {
                        Button { paying = true } label: { HStack { Text("See what Pro adds").fontWeight(.semibold); Spacer(); ProTag() } }
                        Button("Restore purchase") { Task { await store.restore() } }.disabled(store.busy)
                    }
                }
                Section("Your taste") {
                    LabeledContent("Profile", value: OnboardingFile.shared.tastes.first { $0.id == prefs.taste }?.title ?? "Not set")
                    Button(prefs.taste == nil ? "Take the quiz" : "Take the quiz again") { quiz = true }.accessibilityIdentifier("retake")
                }
                Section("Saving") {
                    Picker("Photo format", selection: $prefs.format) { ForEach(PhotoFormat.allCases) { Text($0.title).tag($0) } }
                    Picker("Photo size", selection: $prefs.maxSide) { Text("Full").tag(0); Text("Up to 4096 pixels").tag(4096); Text("Up to 2048 pixels").tag(2048) }
                    Picker("Video quality", selection: $prefs.videoSide) { Text("Full HD").tag(1080); Text("4K").tag(2160) }
                    Picker("Frames per second", selection: $prefs.frameRate) { Text("30").tag(30); Text("60").tag(60) }
                }
                Section {
                    LabeledContent("Studio storage", value: used.map { $0.formatted(.byteCount(style: .file)) } ?? "…")
                } footer: { Text("Copies of the photos and videos you opened. Delete a project in the studio to free its space.") }
                Section {
                    Button("What's new") { news = true }
                    Button("Rate EstiCraft") { requestReview() }
                    if let mail = AppConfig.supportEmail { Button("Contact us") { openURL(URL(string: "mailto:\(mail)")!) } }
                    Button("Terms of use") { openURL(AppConfig.termsURL) }
                    if let url = AppConfig.privacyURL { Button("Privacy policy") { openURL(url) } }
                } footer: { Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"). Editing happens on this phone, and nothing you open is uploaded.") }
                #if DEBUG
                Section("Debug") { Toggle("Unlock Pro", isOn: Binding { UserDefaults.standard.bool(forKey: "debugPro") } set: { UserDefaults.standard.set($0, forKey: "debugPro"); Task { await store.refresh() } }) }
                #endif
            }
            .scrollContentBackground(.hidden).background(Theme.paper).tint(.primary).navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("settings-done") } }
        }
        .errorAlert($store.problem)
        .sheet(isPresented: $paying) { PaywallView() }
        .sheet(isPresented: $quiz) { RetakeQuiz() }
        .sheet(isPresented: $news) { WhatsNewView(news: .shared) }
        .manageSubscriptionsSheet(isPresented: $managing, subscriptionGroupID: AppConfig.subscriptionGroup)
        .task { used = await Self.measure() }
    }

    @concurrent nonisolated private static func measure() async -> Int64 { Files.size }
}

private struct RetakeQuiz: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Prefs.self) private var prefs
    @State private var done = false

    var body: some View {
        VStack {
            if done { Spacer(); TasteResult(taste: prefs.taste); Spacer(); Button("Done") { dismiss() }.buttonStyle(.primary) } else { TasteQuiz { prefs.taste = $0; done = true } }
        }
        .padding(24).padding(.top, 12).background(Theme.paper)
    }
}
