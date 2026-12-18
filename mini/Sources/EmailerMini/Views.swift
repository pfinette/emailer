import AppKit
import SwiftUI

// Emailer Mini is a paper plane in the menu bar. Its window shows only to sign in.

struct RootView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        VStack(spacing: 0) {
            Alerts(c: c).frame(height: 28).padding(.bottom, 10)
            Screen(c: c).frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.body)
        .ignoresSafeArea()
    }
}

/// A coming time in the Mac's own 12- or 24-hour form: "11:00 AM" today, "5:30 AM tomorrow" past midnight.
func clock(_ d: Date?, now: Date = Date()) -> String {
    guard let d else { return "--:--" }
    let t = d.formatted(date: .omitted, time: .shortened)
    return Calendar.current.isDate(d, inSameDayAs: now) ? t : "\(t) tomorrow"
}

/// The menu bar paper plane, Emailer's icon as a template image so macOS tints it like its own icons.
/// It never shows time. A dot just ahead of the tip means new mail waits for Emailer.
enum MenuPlane {
    static let plain = draw(dot: false)
    static let waiting = draw(dot: true)

    /// Phosphor's paper plane, drawn from its SVG so it stays sharp at any size.
    private static let plane: NSImage? = {
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/plane.svg").standardized
        return NSImage(contentsOf: Bundle.main.url(forResource: "plane", withExtension: "svg") ?? dev)
    }()

    private static func draw(dot: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            plane?.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
            if dot {

                // A clear ring keeps the dot apart from the tip.
                let c = NSPoint(x: 19.25, y: 15.25)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: c.x - 3.75, y: c.y - 3.75, width: 7.5, height: 7.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - 2.75, y: c.y - 2.75, width: 5.5, height: 5.5)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// What went wrong, in words beside the window's own buttons, while there is something to say.
private struct Alerts: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            if let e = c.error { Text(firstLine(e)).help(e) }
        }
        .font(Theme.sans(13))
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .offset(y: Theme.drop(13))
        .padding(.leading, 86)
        .padding(.trailing, Theme.margin)
    }
}

private struct Screen: View {
    @ObservedObject var c: Carrier

    var body: some View {
        switch c.phase {
        case .starting, .ready:
            Color.clear
        case .needClient:
            Message(head: "Add a client file", sentence: "Save your Google OAuth client as ~/.config/emailer-mini/client.json, then reopen Emailer Mini.")
        case .needSignIn:
            VStack(alignment: .leading, spacing: 0) {
                Message(head: "Sign in", sentence: "Emailer Mini needs Gmail access to see when new mail arrives.").fixedSize(horizontal: false, vertical: true)
                Key(title: "Sign in") { c.signIn() }.padding(.horizontal, Theme.margin).padding(.top, 20)
                Spacer(minLength: 0)
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Emailer Mini waits five minutes for Google's consent screen.")
        }
    }
}

/// A headline and one sentence under it.
private struct Message: View {
    let head: String
    let sentence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Headline(text: head)
            Text(sentence).font(Theme.sans(15)).lineSpacing(Theme.leading).foregroundStyle(Theme.soft).padding(.horizontal, Theme.margin)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
