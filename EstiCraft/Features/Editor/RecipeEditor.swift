import CoreImage
import SwiftUI

/// The editor for one photo inside a collage, or one clip inside a video.
struct RecipeEditor: View {
    let title: String
    /// Loads the picture to edit on, then what was found in it.
    let source: () async -> RenderSource?
    var analysis: () async -> Analysis = { .empty }
    /// Shown as "Use on all" when set.
    var applyAll: ((EditRecipe) -> Void)?
    let done: (EditRecipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session: EditSession

    init(title: String, recipe: EditRecipe, sections: [EditSection], source: @escaping () async -> RenderSource?, analysis: @escaping () async -> Analysis = { .empty }, applyAll: ((EditRecipe) -> Void)? = nil, done: @escaping (EditRecipe) -> Void) {
        self.title = title; self.source = source; self.analysis = analysis; self.applyAll = applyAll; self.done = done
        _session = State(initialValue: EditSession(recipe, sections: sections))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Button("Cancel") { dismiss() }.hitArea()
                Spacer()
                Button("Undo", systemImage: "arrow.uturn.backward", action: session.undo).labelStyle(.iconOnly).disabled(session.history.past.isEmpty).hitArea()
                Button("Redo", systemImage: "arrow.uturn.forward", action: session.redo).labelStyle(.iconOnly).disabled(session.history.future.isEmpty).hitArea()
                Spacer()
                if let applyAll { Button("Use on all") { applyAll(session.recipe); dismiss() }.hitArea() }
                Button("Done") { done(session.recipe); dismiss() }.fontWeight(.bold).tint(.accentColor).hitArea().padding(.leading, 8).accessibilityIdentifier("recipe-done")
            }
            .font(.subheadline).tint(.primary).padding(.horizontal, 16).frame(height: 50)
            Stage(session: session).overlay { if session.source == nil { ProgressView() } }
            RecipePanel(session: session)
        }
        .background(Theme.ink).preferredColorScheme(.dark).accessibilityLabel(title)
        .task {
            guard session.source == nil else { return }
            session.source = await source()
            session.setAnalysis(await analysis())
        }
    }
}
