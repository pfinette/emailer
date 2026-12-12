import AppKit
import SwiftUI

// hardware-ui quiet form, after Dodo. One typeface, warm greys, and space instead of lines.
// Bundespost yellow marks Send and nothing else.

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
    /// RAL 1032 broom yellow and the posthorn's black, the same in both themes.
    static let postYellow = Color(nsColor: rgb(0xDDB20F))
    static let postBlack = Color(nsColor: rgb(0x231F20))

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

    private static func dynNS(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in rgb(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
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
            .foregroundStyle(Theme.postBlack)
            .fixedSize()
            .offset(y: Theme.drop(13))
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.postYellow))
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
