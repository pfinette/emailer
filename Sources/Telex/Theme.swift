import AppKit
import SwiftUI

// hardware-ui quiet form, after Dodo. One typeface, warm greys, and space instead of lines.
// Broom yellow, Post's, marks Send and nothing else.

enum Theme {
    static let bodyNS = dynNS(0xF3F3F1, 0x2E2E2C)
    static let body = Color(nsColor: bodyNS)
    static let ink = dyn(0x222220, 0xDEDDD7)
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
    /// The highlighter ink behind the selected thread, Dodo's swipe in Telex's yellow. Translucent, so overlaps darken.
    static let marker = Color(nsColor: dynNS(0xF2C200, 0xFFCC00, alpha: 0.42, 0.5))
    /// RAL 1032 broom yellow and ink on it, the same in both themes.
    static let signal = Color(nsColor: rgb(0xDDB20F))
    static let signalInk = Color(nsColor: rgb(0x231F20))

    /// Text starts this far in. Selections reach 12 further out.
    static let margin: CGFloat = 36

    /// Akkurat is a paid font, so the repo can't carry it. Macs without it get the system font.
    private static let akkurat = NSFont(name: "Akkurat-Regular", size: 12) != nil

    static func sans(_ size: CGFloat) -> Font {
        akkurat ? .custom("Akkurat-Regular", fixedSize: size) : .system(size: size).monospacedDigit()
    }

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
    /// Subjects run long, so they are smaller than Post's own headlines.
    var size: CGFloat = 26

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(text).font(Theme.sans(size)).tracking(size * -0.017).lineSpacing(Theme.leading - 4).lineLimit(3)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text(side).font(Theme.sans(13)).foregroundStyle(Theme.soft).fixedSize()
        }
        .padding(.horizontal, Theme.margin)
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

/// The one yellow button. ⌘↵ reaches it through the app's key handler. It never takes focus, so Space can't send.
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
            guard let scroll = enclosingScrollView, !(scroll.verticalScroller is Scroller) else { return }
            scroll.verticalScroller = Scroller()
            scroll.verticalScroller?.alphaValue = 0.5
        }
    }

    private final class Scroller: NSScroller {
        override class var isCompatibleWithOverlayScrollers: Bool { true }
        override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    }
}

/// A highlighter stroke across its frame, after Dodo's. The seed fixes the wobble, so a thread keeps its
/// stroke on every redraw. The pen tips are cut on a slant, the edges waver, and ink pools where the pen lands and lifts.
struct Swipe: Shape {
    let seed: String
    /// Only the pools at the two ends. Filled over the stroke, they darken it where the pen landed and lifted.
    var pools = false

    /// Broader and steadier than Dodo's: one confident pass, a slight tilt, edges that barely waver.
    func path(in rect: CGRect) -> Path {
        var r = Wobble(seed)
        let a = rect.minX - 8 - r.in(0, 2), b = rect.maxX + 7 + r.in(0, 2)
        let mid = rect.midY + 1, half: CGFloat = 12.5
        let rise = r.in(-0.8, 0.8)
        let steps = max(2, Int((b - a) / 40))
        func y(_ i: Int, _ edge: CGFloat) -> CGFloat {
            mid + edge + rise * (CGFloat(i) / CGFloat(steps) - 0.5) + r.in(-0.35, 0.35)
        }
        var pts: [CGPoint] = []
        for i in 0...steps { pts.append(CGPoint(x: a + (b - a) * CGFloat(i) / CGFloat(steps) + (i == 0 ? r.in(2, 4) : 0), y: y(i, -half))) }
        pts.append(CGPoint(x: b + r.in(1, 2), y: mid + rise / 2 + r.in(-1, 1)))
        for i in stride(from: steps, through: 0, by: -1) {
            pts.append(CGPoint(x: a + (b - a) * CGFloat(i) / CGFloat(steps) - (i == steps ? r.in(2, 5) : 0), y: y(i, half)))
        }

        // A closed outline through the midpoints, each point pulling the curve.
        var p = Path()
        func m(_ u: CGPoint, _ v: CGPoint) -> CGPoint { CGPoint(x: (u.x + v.x) / 2, y: (u.y + v.y) / 2) }
        if !pools {
            p.move(to: m(pts[pts.count - 1], pts[0]))
            for i in pts.indices { p.addQuadCurve(to: m(pts[i], pts[(i + 1) % pts.count]), control: pts[i]) }
            p.closeSubpath()
            return p
        }
        // Soft, rounded pools inside each tip, shorter than the stroke, so they read as soaked ink, not caps.
        for (x, w) in [(a + r.in(2, 4), r.in(8, 12)), (b - r.in(10, 14), r.in(6, 9))] {
            let h = half * 2 - r.in(6, 8)
            p.addRoundedRect(in: CGRect(x: x, y: mid - h / 2 + r.in(-0.5, 0.5), width: w, height: h), cornerSize: CGSize(width: w / 2, height: h / 3))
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
