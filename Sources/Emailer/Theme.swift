import AppKit
import SwiftUI
import TextKit

// hardware-ui quiet form, after Dodo. One typeface, warm greys, and space instead of lines.
// Light blue marks Send, the selected thread and the cursor, and nothing else.

enum Theme {
    static let bodyNS = dynNS(0xF3F3F1, 0x2E2E2C)
    static let body = Color(nsColor: bodyNS)
    static let ink = dyn(0x222220, 0xDEDDD7)
    /// The paper plane's blue.
    static let plane = dyn(0x2A8AD4, 0x6CBEF4)
    static let soft = dyn(0x62625E, 0xA6A59E)
    /// The selected mail.
    static let sel = dyn(0xE7E7E3, 0x393936)
    /// The suggestion picked in the list, which is a step lighter than the body.
    static let pick = dyn(0xE7E7E3, 0x52524E)
    /// The button, the field being typed in and the suggestions.
    static let key = dyn(0xFFFFFF, 0x3E3E3B)
    static let edge = dyn(0xDDDDD9, 0x4A4A46)
    /// The reply being written, a step lighter than the thread under it.
    static let sheet = dyn(0xFAFAF8, 0x363633)
    /// The blue highlighter behind the selected thread. Translucent, so overlaps darken.
    static let marker = Color(nsColor: dynNS(0x4FB3F0, 0x3A9EEA, alpha: 0.4, 0.42))
    /// Send's fill, a light blue under dark text, the same in both themes.
    static let signal = Color(nsColor: rgb(0x9CD3F5))
    static let signalInk = Color(nsColor: rgb(0x1B2A36))

    /// Text starts this far in. Selections reach 12 further out.
    static let margin: CGFloat = 36

    /// Akkurat is a paid font, so the repo can't carry it. Macs without it get the system font.
    private static let akkurat = NSFont(name: "Akkurat-Regular", size: 12) != nil
    private static let maple = NSFont(name: "MapleMono-Regular", size: 12) != nil

    static func sans(_ size: CGFloat) -> Font {
        akkurat ? .custom("Akkurat-Regular", fixedSize: size) : .system(size: size).monospacedDigit()
    }

    static func bold(_ size: CGFloat) -> Font {
        akkurat ? .custom("Akkurat-Bold", fixedSize: size) : .system(size: size, weight: .bold)
    }

    static func mono(_ size: CGFloat) -> Font {
        maple ? .custom("MapleMono-Regular", fixedSize: size) : .system(size: size, design: .monospaced)
    }

    static func monoNS(_ size: CGFloat) -> NSFont {
        NSFont(name: "MapleMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Extra line spacing to give 15 pt Maple Mono (or system mono) a calm 25 pt line height.
    static let monoLeading: CGFloat = {
        let f = monoNS(15)
        return max(0, 25 - ceil(f.ascender - f.descender + f.leading))
    }()

    /// Akkurat sits high in its line box. This much lower, its capitals are centered.
    static func drop(_ size: CGFloat) -> CGFloat { akkurat ? size * 0.1 : 0 }

    /// Makes 24 pt lines of 15 pt text. SwiftUI sets Akkurat's own lines 3 pt tighter than the system font's.
    static let leading: CGFloat = akkurat ? 9 : 6

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: dynNS(light, dark))
    }

    private static func dynNS(_ light: UInt32, _ dark: UInt32, alpha la: CGFloat = 1, _ da: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { a in a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark, da) : rgb(light, la) }
    }

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The largest text in the window says where you are.
struct Headline: View {
    let text: String
    var side = ""
    /// Subjects run long, so they are smaller than Emailer's own headlines.
    var size: CGFloat = 26
    /// A subject can be copied. A headline that opens a menu can't, or the words would take the click.
    var selectable = true
    var pad: CGFloat = Theme.margin

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            let t = Text(text).font(Theme.sans(size)).tracking(size * -0.017).lineSpacing(Theme.leading - 4).lineLimit(3)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if selectable { t.textSelection(.enabled) } else { t }
            Spacer(minLength: 0)
            Text(side).font(Theme.sans(13)).foregroundStyle(Theme.soft).fixedSize()
        }
        .padding(.horizontal, pad)
        .padding(.top, 8)
    }
}

/// A key in ink, then the word for what it does. A click does what the key does.
/// It never takes keyboard focus, so Space can't press it.
struct Hint: View {
    let key: String
    let label: String
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(key).foregroundStyle(Theme.ink)
                Text(label).foregroundStyle(hover ? Theme.ink : Theme.soft)
            }
            .font(Theme.sans(13))
            .offset(y: Theme.drop(13))
            .fixedSize()
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .focusable(false)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

/// A plain button, for the rare action that has no key.
struct Key: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.sans(13))
                .foregroundStyle(Theme.ink)
                .offset(y: Theme.drop(13))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.key))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.edge))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The one orange button. ⌘↵ reaches it through the app's key handler. It never takes focus, so Space can't send.
struct SendKey: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("⌘↵").opacity(0.7)
                Text("Send")
            }
            .font(Theme.sans(13))
            .foregroundStyle(Theme.signalInk)
            .fixedSize()
            .offset(y: Theme.drop(13))
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.signal))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel("Send")
    }
}

/// A scroll bar without the system's white track. Goes behind a ScrollView's content.
struct QuietScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ v: NSView, context: Context) {}

    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            guard let scroll = enclosingScrollView, !(scroll.verticalScroller is TextKit.QuietScroller) else { return }
            scroll.verticalScroller = TextKit.QuietScroller()
            scroll.verticalScroller?.alphaValue = 0.5
        }
    }
}

/// A highlighter stroke across its frame, after Dodo's. The seed fixes the wobble, so a thread keeps its
/// stroke on every redraw. The pen tips are cut on a slant, the edges waver, and ink pools where the pen lands and lifts.
struct Swipe: Shape {
    let seed: String
    /// Only the pools at the two ends. Filled over the stroke, they darken it where the pen landed and lifted.
    var pools = false

    /// Broader and steadier than Dodo's: one confident pass, a slight tilt, edges that barely waver,
    /// and chisel tips cut on a slant, as a highlighter's felt is.
    func path(in rect: CGRect) -> Path {
        var r = Wobble(seed)
        let a = rect.minX - 8 - r.in(0, 2), b = rect.maxX + 7 + r.in(0, 2)
        let mid = rect.midY + 1, half: CGFloat = 12.5, slant: CGFloat = 5
        let rise = r.in(-0.8, 0.8)
        let steps = max(2, Int((b - a) / 40))
        func y(_ i: Int, _ edge: CGFloat) -> CGFloat {
            mid + edge + rise * (CGFloat(i) / CGFloat(steps) - 0.5) + r.in(-0.35, 0.35)
        }
        func x(_ i: Int, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo + (hi - lo) * CGFloat(i) / CGFloat(steps) }
        // Top edge left to right, bottom edge right to left. Each tip is a straight cut.
        let top = (0...steps).map { CGPoint(x: x($0, a + slant, b), y: y($0, -half)) }
        let bottom = (0...steps).reversed().map { CGPoint(x: x($0, a, b - slant), y: y($0, half)) }

        var p = Path()
        func m(_ u: CGPoint, _ v: CGPoint) -> CGPoint { CGPoint(x: (u.x + v.x) / 2, y: (u.y + v.y) / 2) }
        func edge(_ pts: [CGPoint]) {
            for i in 1..<pts.count - 1 { p.addQuadCurve(to: m(pts[i], pts[i + 1]), control: pts[i]) }
            p.addLine(to: pts[pts.count - 1])
        }
        if !pools {
            p.move(to: top[0])
            edge(top)
            p.addLine(to: bottom[0])
            edge(bottom)
            p.closeSubpath()
            return p
        }
        // Ink pools in each tip, cut on the same slant, so the ends read as soaked, not capped.
        let inset: CGFloat = 1.5
        let lw = r.in(8, 12), rw = r.in(7, 10)
        for (lo, w) in [(a, lw), (b - slant - rw, rw)] {
            let t = mid - half + inset, u = mid + half - inset
            let k = slant * inset / (2 * half)
            p.move(to: CGPoint(x: lo + slant - k, y: t))
            p.addLine(to: CGPoint(x: lo + slant - k + w, y: t))
            p.addLine(to: CGPoint(x: lo + k + w, y: u))
            p.addLine(to: CGPoint(x: lo + k, y: u))
            p.closeSubpath()
        }
        return p
    }
}

/// A random walk that comes back the same for the same seed.
struct Wobble {
    private var s: UInt64

    init(_ seed: String) {
        s = seed.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }

    mutating func `in`(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return lo + (hi - lo) * CGFloat(z >> 11) / CGFloat(1 << 53)
    }
}
