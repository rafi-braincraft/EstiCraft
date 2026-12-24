import StoreKit
import SwiftUI

/// Says what it costs, what it adds and how to leave without paying, all on one screen.
struct PaywallView: View {
    /// Pro items in the picture being saved. Empty when the person came here on their own.
    var items: [String] = []
    var saveWithout: (() -> Void)?
    var finished: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(Store.self) private var store
    @State private var chosen = AppConfig.yearlyID

    private var gains: [(String, String)] {
        let p = ContentPack.shared
        let options = p.tools.flatMap { t in t.pro == true ? [] : (t.options ?? []).filter { $0.pro == true } }.count
        return [
            ("camera.filters", "\(p.looks.filter { $0.pro == true }.count) more looks and \(p.cameras.filter { $0.pro == true }.count) more cameras"),
            ("sun.horizon", "\(p.scenes.filter { $0.pro == true }.count) more relighting scenes, studio light and refocus"),
            ("sparkles", "\(p.tools.filter { $0.pro == true }.count) more tools and \(options) more textures, borders and colours"),
            ("textformat", "\(Fonts.all.filter(\.pro).count) more fonts and \(p.templates.filter { $0.pro == true }.count) more templates"),
        ]
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { dismiss(); finished() }.labelStyle(.iconOnly).font(.body.weight(.semibold)).tint(.primary).hitArea().accessibilityIdentifier("paywall-close")
                Spacer()
                Button("Restore") { Task { await store.restore(); if store.isPro { finish() } } }.font(.subheadline).tint(.secondary).hitArea()
            }
            .padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ContactStrip().frame(height: 118).padding(.horizontal, -24)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(items.isEmpty ? "EstiCraft Pro" : "You used Pro items").font(Theme.display(.title))
                        if items.isEmpty { Text("Everything in the app, with no limits.").foregroundStyle(.secondary) }
                        else { Text(items.formatted(.list(type: .and))).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(gains, id: \.1) { icon, line in
                            HStack(alignment: .firstTextBaseline, spacing: 12) { Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 24); Text(line).font(.subheadline) }
                        }
                    }
                    plans
                }
                .padding(.horizontal, 24).padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
        .background(Theme.ink).preferredColorScheme(.dark).errorAlert($store.problem)
        .task { if store.products.isEmpty { await store.load() } }
    }

    @ViewBuilder private var plans: some View {
        if store.products.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Plans could not be loaded. Check your connection and try again.").font(.subheadline).foregroundStyle(.secondary)
                Button("Try again") { Task { await store.load() } }.buttonStyle(.quiet)
            }
        } else {
            VStack(spacing: 10) {
                if let y = store.yearly { plan(y, title: "Yearly", detail: store.trialAvailable ? "\(trial(y)) free, then \(y.displayPrice) a year" : "\((y.price / 12).formatted(y.priceFormatStyle)) a month, billed yearly", price: y.displayPrice) }
                if let m = store.monthly { plan(m, title: "Monthly", detail: "Billed every month", price: m.displayPrice) }
            }
        }
    }

    private func trial(_ p: Product) -> String { p.subscription?.introductoryOffer.map { $0.period.formatted(p.subscriptionPeriodFormatStyle) } ?? "" }

    private func plan(_ p: Product, title: String, detail: String, price: String) -> some View {
        let on = chosen == p.id
        return Button { chosen = p.id } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline); Text(detail).font(.footnote).foregroundStyle(.secondary) }
                Spacer()
                Text(price).font(.headline).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 8).circled(on, seed: 2)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).background(Color.primary.opacity(on ? 0.12 : 0.05), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var footer: some View {
        VStack(spacing: 10) {
            let product = store.products.first { $0.id == chosen }
            Button {
                guard let product else { return }
                Task { if await store.buy(product) { finish() } }
            } label: { if store.busy { ProgressView().tint(Theme.ink) } else { Text(chosen == AppConfig.yearlyID && store.trialAvailable ? "Start free trial" : "Get Pro") } }
                .buttonStyle(.primary).disabled(product == nil || store.busy)
            if let saveWithout { Button("Save without them", action: saveWithout).buttonStyle(.quiet).accessibilityIdentifier("save-without") }
            Text(renewal(product)).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                Button("Terms") { openURL(AppConfig.termsURL) }
                if let url = AppConfig.privacyURL { Button("Privacy") { openURL(url) } }
            }
            .font(.caption2).tint(.secondary)
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 8)
    }

    private func renewal(_ p: Product?) -> String {
        guard let p else { return "" }
        let every = p.id == AppConfig.yearlyID ? "year" : "month"
        let start = p.id == AppConfig.yearlyID && store.trialAvailable ? "After the trial you pay \(p.displayPrice) each \(every)" : "You pay \(p.displayPrice) each \(every)"
        return "\(start) until you cancel. Cancel in Settings at least a day before it renews."
    }

    /// While saving, the save options take this screen's place, so it must not close.
    private func finish() { if saveWithout == nil { dismiss() }; finished() }
}

/// A strip of frames in different looks, one of them circled.
struct ContactStrip: View {
    var looks = ["tungsten", "petal", "reel400", "neon", "terracotta", "cobalt"]
    var circled = 2
    @State private var frames: [UIImage] = []

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 6) {
                ForEach(Array(frames.enumerated()), id: \.offset) { i, image in
                    Filled(image: image).frame(width: geo.size.height * 0.72).circledStrip(i == circled)
                }
            }
            .frame(width: geo.size.width, alignment: .center)
        }
        .accessibilityHidden(true)
        .task { if frames.isEmpty { frames = await Self.render(looks) } }
    }

    @concurrent nonisolated private static func render(_ looks: [String]) async -> [UIImage] {
        let arts: [SampleArt] = [.city, .bloom, .coast, .city, .dunes, .still]
        return looks.enumerated().compactMap { i, id in
            var r = EditRecipe(); r.look = LookUse(id: id)
            let source = RenderSource(image: CIImage(cgImage: arts[i % arts.count].image(CGSize(width: 260, height: 360))))
            return Renderer.cgImage(Renderer.render(source, r), colorSpace: Renderer.srgb).map { UIImage(cgImage: $0) }
        }
    }
}

private extension View {
    func circledStrip(_ on: Bool) -> some View { overlay { if on { PencilCircle(seed: 1).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).padding(-7) } }.zIndex(on ? 1 : 0) }
}
