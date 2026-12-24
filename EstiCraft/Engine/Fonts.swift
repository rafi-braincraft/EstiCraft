import UIKit

/// Type for captions. Every face ships with iOS, so nothing has to be licensed or downloaded.
nonisolated struct FontStyle: Identifiable, Hashable, Sendable {
    nonisolated enum Source: Hashable, Sendable {
        case system(weight: CGFloat, width: CGFloat, design: String)
        case named(String)
    }

    let id: String
    let title: String
    let group: String
    let pro: Bool
    let source: Source

    func font(_ size: CGFloat) -> UIFont {
        switch source {
        case let .named(name):
            return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        case let .system(weight, width, design):
            let base = UIFont.systemFont(ofSize: size, weight: .init(weight), width: .init(width))
            let designs: [String: UIFontDescriptor.SystemDesign] = ["serif": .serif, "rounded": .rounded, "mono": .monospaced]
            guard let d = designs[design], let descriptor = base.fontDescriptor.withDesign(d) else { return base }
            return UIFont(descriptor: descriptor, size: size)
        }
    }
}

nonisolated enum Fonts {
    static let groups = ["Grotesk", "Serif", "Typed", "Hand", "Display"]

    static let all: [FontStyle] = {
        let w = UIFont.Weight.self, x = UIFont.Width.self
        func sys(_ id: String, _ title: String, _ group: String, _ weight: UIFont.Weight, _ width: UIFont.Width = .standard, _ design: String = "", pro: Bool = false) -> FontStyle {
            FontStyle(id: id, title: title, group: group, pro: pro, source: .system(weight: weight.rawValue, width: width.rawValue, design: design))
        }
        func named(_ id: String, _ title: String, _ group: String, _ name: String, pro: Bool = true) -> FontStyle {
            FontStyle(id: id, title: title, group: group, pro: pro, source: .named(name))
        }
        return [
            sys("grotesk", "Grotesk", "Grotesk", w.semibold), sys("wide", "Wide", "Grotesk", w.heavy, x.expanded),
            sys("slim", "Slim", "Grotesk", w.bold, x.compressed, pro: true), sys("hairline", "Hairline", "Grotesk", w.ultraLight, pro: true),
            sys("round", "Round", "Grotesk", w.bold, x.standard, "rounded"), named("din", "Signage", "Grotesk", "DINCondensed-Bold"),
            named("futura", "Geometric", "Grotesk", "Futura-Medium"), named("futurax", "Billboard", "Grotesk", "Futura-CondensedExtraBold"),
            sys("newyork", "Editorial", "Serif", w.medium, x.standard, "serif"), named("didot", "Didone", "Serif", "Didot"),
            named("didoti", "Didone italic", "Serif", "Didot-Italic"), named("baskerville", "Bookish", "Serif", "Baskerville"),
            named("bodoni", "Masthead", "Serif", "BodoniSvtyTwoITCTT-Bold"), named("hoefler", "Old style", "Serif", "HoeflerText-Italic"),
            named("palatino", "Humanist", "Serif", "Palatino-Roman"),
            sys("mono", "Mono", "Typed", w.medium, x.standard, "mono"), named("typewriter", "Typewriter", "Typed", "AmericanTypewriter"),
            named("typebold", "Typewriter bold", "Typed", "AmericanTypewriter-Bold"), named("courier", "Carbon copy", "Typed", "CourierNewPSMT"),
            named("menlo", "Terminal", "Typed", "Menlo-Regular"),
            named("noteworthy", "Note", "Hand", "Noteworthy-Light", pro: false), named("bradley", "Postcard", "Hand", "BradleyHandITCTT-Bold"),
            named("marker", "Marker", "Hand", "MarkerFelt-Wide"), named("snell", "Signature", "Hand", "SnellRoundhand"),
            named("savoye", "Ribbon", "Hand", "SavoyeLetPlain"), named("chalk", "Chalk", "Hand", "Chalkduster"),
            named("copperplate", "Engraved", "Display", "Copperplate-Light"), named("rockwell", "Slab", "Display", "Rockwell-Bold"),
            named("party", "Party", "Display", "PartyLetPlain"), named("academy", "Certificate", "Display", "AcademyEngravedLetPlain"),
            named("papyrus", "Travelogue", "Display", "Papyrus"), named("zapfino", "Flourish", "Display", "Zapfino"),
        ]
    }()

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func style(_ id: String) -> FontStyle { byID[id] ?? all[0] }
}
