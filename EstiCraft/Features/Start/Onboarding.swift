import SwiftUI

nonisolated struct OnboardingFile: Codable, Sendable {
    nonisolated struct Goal: Codable, Hashable, Identifiable, Sendable { var id: String; var title: String; var icon: String }
    nonisolated struct Choice: Codable, Hashable, Sendable { var art: String; var look: String; var taste: String }
    nonisolated struct Taste: Codable, Hashable, Identifiable, Sendable { var id: String; var title: String; var line: String }
    var version: Int
    var goals: [Goal]
    var rounds: [[Choice]]
    var tastes: [Taste]

    static let shared: OnboardingFile = ContentFiles.decode("onboarding")

    /// The taste chosen most often. A tie goes to the one chosen first.
    static func taste(from picks: [String]) -> String? {
        let counts = Dictionary(grouping: picks, by: \.self).mapValues(\.count)
        return picks.max { a, b in counts[a]! == counts[b]! ? picks.firstIndex(of: a)! > picks.firstIndex(of: b)! : counts[a]! < counts[b]! }
    }
}

struct OnboardingView: View {
    let finished: () -> Void
    @Environment(Prefs.self) private var prefs
    @State private var step = 0
    @State private var goals: Set<String> = []
    @State private var paying = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if step > 0 { Button("Back", systemImage: "chevron.left") { step -= 1 }.labelStyle(.iconOnly).hitArea() }
                Spacer()
                if step < 3 { Button("Skip") { finished() }.font(.subheadline).foregroundStyle(.secondary).hitArea().accessibilityIdentifier("skip") }
            }
            .tint(.primary).padding(.horizontal, 14).frame(height: 48)
            Group {
                switch step {
                case 0: welcome
                case 1: goal
                case 2: TasteQuiz { prefs.taste = $0; step = 3 }.padding(.horizontal, 24)
                default: result
                }
            }
            .frame(maxHeight: .infinity).transition(.opacity)
        }
        .animation(.easeOut(duration: 0.25), value: step).background(Theme.paper)
        .sheet(isPresented: $paying) { PaywallView(finished: finished) }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            ContactStrip().frame(height: 210).padding(.horizontal, -24)
            Text("Mark the ones\nworth keeping").font(Theme.display(.largeTitle)).padding(.top, 18).fixedSize(horizontal: false, vertical: true)
            Text("Film looks, relighting, collages and short videos. Your photos stay on this phone.").foregroundStyle(.secondary)
            Spacer()
            Button("Start") { step = 1 }.buttonStyle(.primary).accessibilityIdentifier("start")
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
    }

    private var goal: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What do you want to make?").font(Theme.display(.title)).fixedSize(horizontal: false, vertical: true)
            Text("Choose any that fit.").foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Array(OnboardingFile.shared.goals.enumerated()), id: \.element.id) { i, g in
                    let on = goals.contains(g.id)
                    Button { if on { goals.remove(g.id) } else { goals.insert(g.id) } } label: {
                        HStack(spacing: 14) { Image(systemName: g.icon).frame(width: 26); Text(g.title).font(.headline).padding(.horizontal, 10).padding(.vertical, 6).circled(on, seed: Double(i)); Spacer() }.frame(minHeight: 60).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("goal-\(g.id)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer()
            Button("Continue") { prefs.answers["goals"] = goals.sorted(); step = 2 }.buttonStyle(.primary).accessibilityIdentifier("continue")
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            TasteResult(taste: prefs.taste)
            Spacer()
            Button("Open the studio", action: finished).buttonStyle(.primary).accessibilityIdentifier("open-studio")
            Button("See what Pro adds") { paying = true }.buttonStyle(.quiet)
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
    }
}

/// Five rounds of "which frame would you keep?". Settings offers it again.
struct TasteQuiz: View {
    let done: (String?) -> Void
    @State private var round = 0
    @State private var picks: [String] = []
    @State private var chosen: String?

    var body: some View {
        let rounds = OnboardingFile.shared.rounds
        VStack(alignment: .leading, spacing: 16) {
            Text("Which frame would you keep?").font(Theme.display(.title)).fixedSize(horizontal: false, vertical: true)
            Text("\(round + 1) of \(rounds.count)").font(Theme.mark).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 18) {
                ForEach(Array(rounds[round].enumerated()), id: \.element) { i, c in
                    Button { choose(c) } label: { LookArt(look: c.look, art: SampleArt(rawValue: c.art) ?? .dunes).aspectRatio(0.78, contentMode: .fit).circled(chosen == c.look, seed: Double(i), width: 4) }
                        .buttonStyle(.plain).disabled(chosen != nil).zIndex(chosen == c.look ? 1 : 0)
                        .accessibilityLabel(ContentPack.shared.look(c.look).map { "\($0.title). \($0.story)" } ?? "Picture").accessibilityIdentifier("frame-choice-\(i)")
                }
            }
            .id(round).transition(.opacity)
            Spacer(minLength: 0)
        }
    }

    private func choose(_ c: OnboardingFile.Choice) {
        chosen = c.look; picks.append(c.taste)
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            if round + 1 < OnboardingFile.shared.rounds.count { withAnimation { round += 1; chosen = nil } } else { done(OnboardingFile.taste(from: picks)) }
        }
    }
}

struct TasteResult: View {
    let taste: String?

    var body: some View {
        let t = OnboardingFile.shared.tastes.first { $0.id == taste } ?? OnboardingFile.shared.tastes[0]
        let looks = ContentPack.shared.looks.filter { $0.tastes?.contains(t.id) == true }
        VStack(alignment: .leading, spacing: 16) {
            Text("Your taste").font(.subheadline).foregroundStyle(.secondary)
            Text(t.title).font(Theme.display(.largeTitle)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("taste-title")
            Text(t.line).font(.title3).fixedSize(horizontal: false, vertical: true)
            ContactStrip(looks: looks.prefix(5).map(\.id)).frame(height: 150).padding(.horizontal, -24).padding(.vertical, 8)
            Text("\(looks.prefix(5).map(\.title).formatted(.list(type: .and))) will come first when you edit.").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
