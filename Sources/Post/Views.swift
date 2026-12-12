import AppKit
import SwiftUI
import WebKit

// The window is the screen: the round as a list, one message in the reader, or
// a reply. Between rounds Post is only a posthorn in the menu bar.

struct RootView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        VStack(spacing: 0) {
            Alerts(c: c).frame(height: 28).padding(.bottom, 10)
            if c.mode == .reply, let d = c.reply {
                Composer(c: c, d: d, isReply: true)
            } else {
                Screen(c: c).frame(maxHeight: .infinity)
                Footer(c: c)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.body)
        .ignoresSafeArea()
    }
}

/// The New mail window.
struct ComposeView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        Composer(c: c, d: c.compose, isReply: false)
            .padding(.top, 38)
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

/// Today's mail shows its time; older mail its weekday too.
private func when(_ d: Date) -> String {
    Calendar.current.isDateInToday(d) ? clock(d) : "\(d.formatted(.dateTime.weekday(.abbreviated))) \(clock(d))"
}

/// The menu bar posthorn, a template image so macOS tints it like its own icons.
/// It never shows time. A dot means a round is waiting.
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
        HStack(spacing: 16) {
            Spacer(minLength: 0)
            if let n = c.notice {
                Text(n)
            } else if let e = c.error {
                Text(firstLine(e)).help(e)
            }
            if c.mode == .list && c.earlyToday > 0 {
                Text("\(c.earlyToday) fetched early").fixedSize().help("Rounds you fetched before their time today.")
            }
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
        case .starting:
            Color.clear
        case .needClient:
            Message(head: "Add a client file", sentence: "Save your Google OAuth client as ~/.config/post/client.json, then reopen Post.")
        case .needSignIn:
            VStack(alignment: .leading, spacing: 0) {
                Message(head: "Sign in", sentence: "Post needs Gmail access to read, send and trash mail.").fixedSize(horizontal: false, vertical: true)
                Key(title: "Sign in") { c.signIn() }.padding(.horizontal, Theme.margin).padding(.top, 20)
                Spacer(minLength: 0)
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Post waits five minutes for Google's consent screen.")
        case .ready where c.rows.isEmpty:
            Message(head: "Next delivery \(clock(c.next))", sentence: "Close Gmail. Mail arrives every \(c.saved.every) minutes.")
        case .ready where c.mode == .read:
            Reader(c: c)
        case .ready:
            VStack(spacing: 0) {
                Headline(text: "\(c.rows.count) left", side: "Delivered \(clock(c.delivered))")
                Rows(c: c)
            }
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

private struct Rows: View {
    @ObservedObject var c: Carrier
    @State private var hover: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(c.rows.enumerated()), id: \.element.id) { i, m in
                        Row(m: m, selected: i == c.sel, hovered: hover == m.id)
                            .onHover { hover = $0 ? m.id : (hover == m.id ? nil : hover) }
                            .onTapGesture {
                                c.sel = i
                                c.read()
                            }
                            .accessibilityAction(named: "Keep") { c.act(i, .keep) }
                            .accessibilityAction(named: "Archive") { c.act(i, .archive) }
                            .accessibilityAction(named: "Trash") { c.act(i, .trash) }
                            .accessibilityAction(named: "Open in Gmail") { c.act(i, .open) }
                            .id(m.id)
                    }
                }
                .padding(.horizontal, Theme.margin - 12)
                .padding(.vertical, 14)
                .background(QuietScroller())
            }
            .scrollIndicators(.automatic)
            .onChange(of: c.sel) { _, i in
                if c.rows.indices.contains(i) { proxy.scrollTo(c.rows[i].id) }
            }
        }
    }
}

/// Sender, subject, time. A click reads it.
private struct Row: View {
    let m: Mail
    let selected: Bool
    let hovered: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(m.from).foregroundStyle(Theme.ink).frame(width: 142, alignment: .leading)
            Text(m.subject.isEmpty ? "(no subject)" : m.subject).foregroundStyle(selected ? Theme.ink : Theme.soft)
            Spacer(minLength: 0)
            Text(when(m.at)).font(Theme.sans(12)).foregroundStyle(Theme.soft).fixedSize()
        }
        .font(Theme.sans(15))
        .lineLimit(1)
        .offset(y: Theme.drop(15))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.sel).opacity(selected ? 1 : hovered ? 0.5 : 0))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Subject, sender, recipients, body. Nothing else.
private struct Reader: View {
    @ObservedObject var c: Carrier

    var body: some View {
        if let m = c.current {
            let l = c.letters[m.id]
            VStack(alignment: .leading, spacing: 0) {
                Headline(text: m.subject.isEmpty ? "(no subject)" : m.subject, side: c.place, size: 22)
                VStack(alignment: .leading, spacing: Theme.leading - 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(m.from).foregroundStyle(Theme.ink)
                        if let a = l.flatMap({ addresses($0.from).first }), a.email != m.from {
                            Text(a.email)
                        }
                        Spacer(minLength: 8)
                        Text(when(m.at))
                    }
                    if let l {
                        Text(recipients(l))
                        if !l.attachments.isEmpty {
                            Text("Attachments open in Gmail: \(l.attachments.joined(separator: ", "))")
                        }
                    }
                }
                .font(Theme.sans(13))
                .lineSpacing(Theme.leading - 2)
                .foregroundStyle(Theme.soft)
                .lineLimit(2)
                .textSelection(.enabled)
                .padding(.horizontal, Theme.margin)
                .padding(.top, 14)
                .padding(.bottom, 8)

                if let l {
                    if let t = l.text {
                        ScrollView {
                            Text(linked(t))
                                .font(Theme.sans(15))
                                .lineSpacing(Theme.leading)
                                .foregroundStyle(Theme.ink)
                                .tint(Theme.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: 600, alignment: .leading)
                                .padding(.horizontal, Theme.margin)
                                .padding(.top, 20)
                                .padding(.bottom, 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(QuietScroller())
                        }
                    } else if let h = l.html {
                        // HTML mail is made for white paper, so it gets a white sheet in both themes.
                        // Its body carries an 8 pt margin of its own; 4 more lines the text up with the header.
                        MailWeb(html: h).padding(4).background(.white).clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(.horizontal, Theme.margin - 12).padding(.top, 8)
                    } else {
                        Text("This message has nothing to read here. G opens it in Gmail.")
                            .font(Theme.sans(15)).foregroundStyle(Theme.soft)
                            .padding(.horizontal, Theme.margin).padding(.top, 12)
                        Spacer(minLength: 0)
                    }
                } else {
                    Color.clear
                }
            }
        }
    }

    /// "To you, Marc Schröder   Cc Ana Ruiz"
    private func recipients(_ l: Letter) -> String {
        func names(_ h: String) -> String {
            addresses(h).map { a in
                a.email.caseInsensitiveCompare(c.email) == .orderedSame ? "you" : (a.name.isEmpty ? a.email : a.name)
            }.joined(separator: ", ")
        }
        let to = names(l.to)
        let cc = names(l.cc)
        return [to.isEmpty ? "" : "To \(to)", cc.isEmpty ? "" : "Cc \(cc)"].filter { !$0.isEmpty }.joined(separator: "   ")
    }

    /// Plain text with its URLs made clickable.
    private func linked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: s, range: NSRange(s.startIndex..., in: s)) ?? [] {
            if let url = match.url, let r = Range(match.range, in: s), let ar = Range(r, in: a) {
                a[ar].link = url
                a[ar].underlineStyle = .single
            }
        }
        return a
    }
}

/// HTML mail in the one shared web view.
private struct MailWeb: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView { Mailroom.web }

    func updateNSView(_ w: WKWebView, context: Context) {
        guard Mailroom.shown != html else { return }
        Mailroom.shown = html
        w.loadHTMLString(html, baseURL: nil)
    }
}

/// One web view for HTML mail, made at launch, because the first one costs about a fifth of a second.
/// Scripts are off, remote content is blocked (tracking pixels included), and links open in the browser.
@MainActor
enum Mailroom {
    static var shown = ""
    private static let links = Links()

    static let web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = links
        return w
    }()

    static func warm() {
        _ = web
        Task {
            let rule = #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#
            if let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "post.remote", encodedContentRuleList: rule) {
                web.configuration.userContentController.add(list)
            }
        }
    }

    /// The view only ever shows the HTML Post hands it. Clicked links go to the browser; forms,
    /// redirects and everything else that would leave the page are cancelled.
    private final class Links: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .linkActivated, let url = action.request.url {
                NSWorkspace.shared.open(url)
            }
            return action.request.url?.scheme == "about" ? .allow : .cancel
        }
    }
}

/// The keys the screen takes, printed. The footer is the manual.
private struct Footer: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack(spacing: 16) {
            if c.phase == .ready && !c.rows.isEmpty {
                if c.mode == .read {
                    Hint(key: "esc", label: "Back") { c.mode = .list }
                }
                Hint(key: "Space", label: "Keep") { c.act(c.sel, .keep) }
                Hint(key: "E", label: "Archive") { c.act(c.sel, .archive) }
                    .help("Mark read and archive")
                Hint(key: "D", label: "Trash") { c.act(c.sel, .trash) }
                Hint(key: "G", label: "Gmail") { c.act(c.sel, .open) }
            }
            Spacer(minLength: 0)
            if c.mode == .read {
                Hint(key: "R", label: "Reply all", enabled: c.current.map { c.letters[$0.id] != nil } ?? false) { c.startReply() }
            } else if c.phase == .ready {
                ViewThatFits {
                    Hint(key: "⌘R", label: "Fetch now") { c.fetchNow() }
                        .help("Pull the next round early. Post counts each one.")
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
        .padding(.horizontal, Theme.margin)
        .frame(height: 68)
    }
}
