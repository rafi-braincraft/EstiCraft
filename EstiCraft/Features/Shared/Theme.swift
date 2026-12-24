import SwiftUI

/// The look of the app: a contact sheet marked up with a grease pencil. Neutral greys keep out of
/// the way of the photos, and vermilion is used only for marks the person makes.
enum Theme {
    static let ink = Color(hex: "#0E0E0F")
    static let panel = Color(hex: "#19191B")
    static let line = Color.primary.opacity(0.12)
    /// Behind everything outside the editors. Follows the system appearance.
    static let paper = Color(.paper)

    static func display(_ style: Font.TextStyle) -> Font { .system(style, weight: .heavy).width(.expanded) }
    /// Frame numbers, counters and other small print.
    static let mark = Font.system(.caption2, design: .monospaced).weight(.medium)
}

extension Color {
    init(hex: String) {
        let c = RGB(hex)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b)
    }

    var hex: String {
        let c = UIColor(self).cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0]
        let v = (c.count < 3 ? [c[0], c[0], c[0]] : Array(c[0..<3])).map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v[0], v[1], v[2])
    }
}

/// One loose turn of a grease pencil, a little more than closed.
struct PencilCircle: Shape {
    var seed = 0.0

    func path(in r: CGRect) -> Path {
        Path { p in
            for i in 0...72 {
                let k = Double(i) / 72, t = k * 2.3 * .pi - 2.3
                let wobble = 1 + 0.028 * sin(t * 2.3 + seed) + 0.05 * (k - 0.5)
                let q = CGPoint(x: r.midX + cos(t) * r.width / 2 * wobble, y: r.midY + sin(t) * r.height / 2 * wobble)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
    }
}

/// Circles its content when chosen.
struct Circled: ViewModifier {
    var on: Bool
    var seed = 0.0
    var width = 2.5
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.overlay {
            PencilCircle(seed: seed).trim(from: 0, to: on ? 1 : 0)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                .opacity(on ? 1 : 0).animation(still ? nil : .easeOut(duration: 0.28), value: on).allowsHitTesting(false)
        }
    }
}

extension View {
    func circled(_ on: Bool, seed: Double = 0, width: Double = 2.5) -> some View { modifier(Circled(on: on, seed: seed, width: width)) }
    /// Makes a small icon easy to hit.
    func hitArea(_ size: CGFloat = 44) -> some View { frame(minWidth: size, minHeight: size).contentShape(.rect) }
}

struct PrimaryButton: ButtonStyle {
    var wide = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Theme.ink)
            .frame(maxWidth: wide ? .infinity : nil).padding(.vertical, 15).padding(.horizontal, 22)
            .background(Color.accentColor.opacity(enabled ? 1 : 0.4), in: .rect(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.8 : 1).contentShape(.rect)
    }
}

struct QuietButton: ButtonStyle {
    var wide = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: wide ? .infinity : nil).padding(.vertical, 14).padding(.horizontal, 20)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08), in: .rect(cornerRadius: 6)).contentShape(.rect)
    }
}

extension ButtonStyle where Self == PrimaryButton {
    static var primary: PrimaryButton { PrimaryButton() }
    static func primary(wide: Bool) -> PrimaryButton { PrimaryButton(wide: wide) }
}

extension ButtonStyle where Self == QuietButton {
    static var quiet: QuietButton { QuietButton() }
    static func quiet(wide: Bool) -> QuietButton { QuietButton(wide: wide) }
}

struct ProTag: View {
    var body: some View {
        Text("PRO").font(.system(size: 9, weight: .heavy).width(.expanded)).padding(.horizontal, 4).padding(.vertical, 2)
            // The colour by name, because `accentColor` follows the tint of the list around it.
            .foregroundStyle(Theme.ink).background(Color(.accent), in: .rect(cornerRadius: 2)).accessibilityLabel("Pro")
    }
}

/// A row of short labels with one chosen.
struct ChipRow<ID: Hashable>: View {
    let items: [(id: ID, title: String)]
    @Binding var selection: ID
    var spacing = 20.0

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing) {
                ForEach(items, id: \.id) { item in
                    Button { selection = item.id } label: {
                        Text(item.title).font(.subheadline.weight(selection == item.id ? .bold : .regular))
                            .foregroundStyle(selection == item.id ? Color.primary : .secondary)
                            .padding(.vertical, 6).overlay(alignment: .bottom) { Rectangle().fill(selection == item.id ? Color.accentColor : .clear).frame(height: 2) }
                            .hitArea()
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(selection == item.id ? .isSelected : [])
                }
            }
            .padding(.horizontal, 18)
        }
        .scrollIndicators(.hidden)
    }
}

/// What something was like when a gesture began.
///
/// Each gesture keeps its own, because fingers never lift at the same moment: with one start for all,
/// the finger that stays would apply its whole movement a second time. A gesture that the system
/// cancels never ends, so a new one is recognised by where it began.
struct Grip<Value> {
    private var value: Value?
    private var origin = CGPoint.zero

    var isIdle: Bool { value == nil }
    func isNew(_ start: CGPoint) -> Bool { value == nil || origin != start }

    mutating func hold(_ current: Value, _ start: CGPoint) -> Value {
        if let value, origin == start { return value }
        value = current; origin = start
        return current
    }

    mutating func release() { value = nil }
}

/// A slider that moves like a ruler under a fixed needle. Fine control matters more here than reach.
struct Ruler: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var reset = 0.0
    /// Called once when a drag starts, before the value changes.
    var began: () -> Void = {}
    /// Turns the value into words when it is not a percentage.
    var format: ((Double) -> String)?
    @State private var grip = Grip<Double>()

    private var shown: String {
        if let format { return format(value) }
        let n = Int((value * 100).rounded())
        return range.lowerBound < 0 && n > 0 ? "+\(n)" : "\(n)"
    }
    private let scale = 250.0

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Button { began(); value = reset } label: { Text(shown).monospacedDigit().fontWeight(.semibold).foregroundStyle(abs(value - reset) < 0.005 ? Color.secondary : .primary).hitArea(36) }
                    .buttonStyle(.plain).accessibilityHidden(true)
            }
            .font(.footnote).padding(.horizontal, 20).frame(height: 30)
            Canvas { ctx, size in
                let mid = size.width / 2, first = Int((range.lowerBound * 40).rounded()), last = Int((range.upperBound * 40).rounded())
                for i in first...last {
                    let x = mid + (Double(i) / 40 - value) * scale
                    guard x > -2, x < size.width + 2 else { continue }
                    let major = i.isMultiple(of: 10), fade = 1 - abs(x - mid) / mid
                    ctx.fill(Path(CGRect(x: x - 0.75, y: size.height / 2 - (major ? 9 : 5), width: 1.5, height: major ? 18 : 10)), with: .color(.primary.opacity((major ? 0.8 : 0.4) * fade)))
                }
                let origin = mid + (reset - value) * scale
                ctx.fill(Path(ellipseIn: CGRect(x: origin - 2.5, y: size.height / 2 - 18, width: 5, height: 5)), with: .color(.primary.opacity(0.7)))
                ctx.fill(Path(CGRect(x: mid - 1.25, y: size.height / 2 - 14, width: 2.5, height: 28)), with: .color(.accentColor))
            }
            .frame(height: 44).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                if grip.isNew(g.startLocation) { began() }
                var v = min(max(grip.hold(value, g.startLocation) - g.translation.width / scale, range.lowerBound), range.upperBound)
                if abs(v - reset) < 0.012 { v = reset }
                if v != value { value = v }
            }.onEnded { _ in grip.release() })
            .sensoryFeedback(.selection, trigger: abs(value - reset) < 0.0005)
            .accessibilityElement().accessibilityLabel(title).accessibilityValue(shown).accessibilityIdentifier("ruler")
            .accessibilityAdjustableAction { d in began(); value = min(max(value + (d == .increment ? 0.05 : -0.05), range.lowerBound), range.upperBound) }
        }
    }
}

/// A photo cropped to fill its frame. `scaledToFill` alone spills outside the space it was given.
struct Filled: View {
    let image: UIImage

    var body: some View {
        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
    }
}

/// A way out for sheets whose picture takes the swipes that would close them.
private struct CloseButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white).padding(9).background(.black.opacity(0.55), in: .circle).hitArea() }
                .buttonStyle(.plain).padding(.top, 14).padding(.trailing, 12).accessibilityLabel("Close").accessibilityIdentifier("close-sheet")
        }
    }
}

extension View {
    func closeButton() -> some View { modifier(CloseButton()) }
}

struct Notice: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var symbol = "checkmark"
}

extension View {
    /// A short message at the bottom that leaves by itself.
    func notice(_ notice: Binding<Notice?>) -> some View {
        overlay(alignment: .bottom) {
            if let n = notice.wrappedValue {
                Label(n.text, systemImage: n.symbol).font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 12)
                    .foregroundStyle(.white).background(Color(white: 0.14), in: .rect(cornerRadius: 6)).padding(.bottom, 90)
                    .transition(.move(edge: .bottom).combined(with: .opacity)).id(n.id)
                    .task { AccessibilityNotification.Announcement(n.text).post(); try? await Task.sleep(for: .seconds(2.6)); if notice.wrappedValue?.id == n.id { notice.wrappedValue = nil } }
            }
        }
        .animation(.snappy, value: notice.wrappedValue)
    }

    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Something went wrong", isPresented: Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }) { Button("OK") {} } message: { Text(message.wrappedValue ?? "") }
    }
}
