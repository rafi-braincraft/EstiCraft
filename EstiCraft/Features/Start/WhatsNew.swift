import SwiftUI

nonisolated struct NewsFile: Codable, Identifiable, Sendable {
    nonisolated struct Item: Codable, Hashable, Sendable { var icon: String; var title: String; var text: String }
    var version: Int
    var title: String
    var items: [Item]
    var id: Int { version }

    static let shared: NewsFile = ContentFiles.decode("whatsnew")
}

/// Shown once after an update.
struct WhatsNewView: View {
    let news: NewsFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("What's new").font(.subheadline).foregroundStyle(.secondary)
            Text(news.title).font(Theme.display(.largeTitle))
            ForEach(news.items, id: \.self) { item in
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: item.icon).font(.title3).foregroundStyle(Color.accentColor).frame(width: 32)
                    VStack(alignment: .leading, spacing: 4) { Text(item.title).font(.headline); Text(item.text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            Spacer()
            Button("Continue") { dismiss() }.buttonStyle(.primary).accessibilityIdentifier("news-continue")
        }
        .padding(24).padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.paper)
    }
}
