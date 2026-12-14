import AppKit
import SwiftUI

// Post is a posthorn in the menu bar. Its window shows only to sign in.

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

private let clockFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

func clock(_ d: Date?) -> String {
    d.map(clockFormat.string) ?? "--:--"
}

/// The menu bar posthorn, a template image so macOS tints it like its own icons.
/// It never shows time. A dot means new mail waits for Telex.
enum MenuHorn {
    static let plain = draw(dot: false)
    static let waiting = draw(dot: true)

    /// The Bundespost posthorn, drawn from its SVG so it stays sharp at any size.
    private static let horn: NSImage? = {
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/posthorn.svg").standardized
        return NSImage(contentsOf: Bundle.main.url(forResource: "posthorn", withExtension: "svg") ?? dev)
    }()

    /// As tall as the boxed icons beside it, and half a point low, because the bell carries the weight.
    private static func draw(dot: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
            let h: CGFloat = 15.5
            let w = h / (horn.map { $0.size.height / $0.size.width } ?? 0.8)
            horn?.draw(in: NSRect(x: 0, y: (18 - h) / 2 - 0.5, width: w, height: h))
            if dot {

                // A clear ring keeps the dot apart from the horn's bell.
                let c = NSPoint(x: 21, y: 14)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: c.x - 4.25, y: c.y - 4.25, width: 8.5, height: 8.5)).fill()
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
            Message(head: "Add a client file", sentence: "Save your Google OAuth client as ~/.config/post/client.json, then reopen Post.")
        case .needSignIn:
            VStack(alignment: .leading, spacing: 0) {
                Message(head: "Sign in", sentence: "Post needs Gmail access to see when new mail arrives.").fixedSize(horizontal: false, vertical: true)
                Key(title: "Sign in") { c.signIn() }.padding(.horizontal, Theme.margin).padding(.top, 20)
                Spacer(minLength: 0)
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Post waits five minutes for Google's consent screen.")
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
