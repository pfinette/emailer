import AppKit
import SwiftUI
import WebKit
import TextKit

// One fixed, spacious window: wide inbox with room to breathe, a centered reading column,
// and an in-place split when replying. The window stays put as you move between modes.

struct RootView: View {
    @ObservedObject var d: Desk

    var body: some View {
        GeometryReader { g in
            let reply = d.mode == .reply ? d.reply : nil
            let beside = reply != nil && g.size.width >= Beside.least
            let wide = g.size.width >= 920
            let pad: CGFloat = wide ? 52 : Theme.margin
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Alerts(d: d, pad: pad).frame(height: 28).padding(.bottom, 10)
                    Screen(d: d, beside: beside, wide: wide, pad: pad).frame(maxHeight: .infinity)
                    if let reply {
                        if !beside { ComposerBar(c: d, d: reply, isReply: true) }
                    } else if d.showsCover {
                        CoverFooter(d: d, pad: pad)
                    } else {
                        Footer(d: d, pad: pad)
                    }
                }
                if beside, let reply {
                    VStack(spacing: 0) {
                        Composer(c: d, d: reply, isReply: true)
                        ComposerBar(c: d, d: reply, isReply: true)
                    }
                    // To sits level with the subject.
                    .padding(.top, 38)
                    .frame(width: Beside.replyWidth(in: g.size.width))
                    .background(Theme.sheet)
                }
            }
        }
        .background(Theme.body)
        .overlay(alignment: .top) { if d.palette != nil { Palette(d: d) } }
        .ignoresSafeArea()
    }
}

/// Layout geometry for the fixed wide window, centered reader and in-place reply split.
enum Beside {
    static let window: CGFloat = 1240
    static let content: CGFloat = 660
    static let reader: CGFloat = content + 2 * Theme.margin
    static let plain: CGFloat = 600
    /// The narrowest window with room for thread and reply side by side.
    static let least: CGFloat = 1080

    /// The reply column width when sitting beside the thread.
    static func replyWidth(in total: CGFloat) -> CGFloat {
        min(600, max(480, floor(total * 0.48)))
    }
}

/// ⌘K: every command, filtered as you type, with its key beside it. / opens it for a Gmail search only.
private struct Palette: View {
    @ObservedObject var d: Desk
    @FocusState private var focused: Bool

    var body: some View {
        let items = d.paletteItems
        VStack(alignment: .leading, spacing: 0) {
            TextField(d.finding ? "Search Gmail, as in from:lena has:attachment"
                      : d.watching != nil ? "Check back when? fri, dec 3, in 2w, or ↵ for a week"
                      : "Type a command, or words to search Gmail",
                      text: Binding(get: { d.palette ?? "" }, set: { d.palette = $0; d.paletteSel = 0 }))
                .textFieldStyle(.plain)
                .font(Theme.sans(17))
                .foregroundStyle(Theme.ink)
                .tint(Color(.caret))
                .focused($focused)
                .padding(.horizontal, 20)
                .frame(height: 52)
            if !items.isEmpty {
                ScrollViewReader { p in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                                PaletteRow(c: c, on: i == d.paletteSel) { d.runPalette(i) }.id(i)
                            }
                        }
                        .padding(.bottom, 10)
                    }
                    .frame(maxHeight: 36 * 9 + 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: d.paletteSel) { p.scrollTo(d.paletteSel) }
                }
            }
        }
        .frame(width: 520)
        .background {
            RoundedRectangle(cornerRadius: 8).fill(Theme.sheet)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        }
        .padding(.top, 64)
        .onAppear { focused = true }
        .onChange(of: focused) { if !focused { d.closePalette() } }
    }
}

private struct PaletteRow: View {
    let c: Desk.Command
    let on: Bool
    let run: () -> Void

    var body: some View {
        HStack {
            Text(c.title).font(Theme.sans(15)).foregroundStyle(Theme.ink).lineLimit(1)
                .padding(.horizontal, 2)
                .background {
                    if on {
                        ZStack {
                            Swipe(seed: c.title).fill(Theme.marker)
                            Swipe(seed: c.title, pools: true).fill(Theme.marker.opacity(0.6))
                        }
                    }
                }
            Spacer(minLength: 16)
            Text(c.key).font(Theme.sans(13)).foregroundStyle(Theme.soft)
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
        .contentShape(Rectangle())
        .onTapGesture(perform: run)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: c.title, run)
    }
}

/// What went wrong, or what just happened, in words beside the window's own buttons.
private struct Alerts: View {
    @ObservedObject var d: Desk
    var pad: CGFloat = Theme.margin

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            if let n = d.notice {
                Text(n)
            } else if let e = d.error {
                Text(firstLine(e)).help(e)
            }
        }
        .font(Theme.sans(13))
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .offset(y: Theme.drop(13))
        .padding(.leading, 86)
        .padding(.trailing, pad)
    }
}

private struct Screen: View {
    @ObservedObject var d: Desk
    let beside: Bool
    let wide: Bool
    let pad: CGFloat

    var body: some View {
        switch d.phase {
        case .starting:
            Loading(line: "Reading the inbox")
        case .needClient:
            Message(head: "Add a client file", sentence: "Save your Google OAuth client as ~/.config/emailer/client.json, then reopen Emailer.")
        case .needSignIn:
            VStack(alignment: .leading, spacing: 0) {
                Message(head: "Sign in", sentence: "Emailer needs Gmail access to read, send and file mail.").fixedSize(horizontal: false, vertical: true)
                Key(title: "Sign in") { d.signIn() }.padding(.horizontal, Theme.margin).padding(.top, 20)
                Spacer(minLength: 0)
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Emailer waits five minutes for Google's consent screen.")
        case .ready where d.showsCover:
            Loading(line: "Emailer Mini dots when mail comes.")
        case .ready where d.mode != .list && d.current != nil:
            ThreadView(d: d, beside: beside)
        case .ready where !d.loaded && d.box == .inbox:
            Loading(line: "Reading the inbox")
        case .ready:
            VStack(spacing: 0) {
                ViewMenu(d: d, pad: pad)
                if !d.rows.isEmpty {
                    Rows(d: d, wide: wide, pad: pad)
                } else if !d.loaded {
                    Spacer(minLength: 0)
                } else if d.search == nil, d.box == .inbox || d.box.gated {
                    Rest(d: d)
                } else {
                    Text(empty).font(Theme.sans(15)).foregroundStyle(Theme.soft).offset(y: Theme.drop(15))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, pad).padding(.top, 18)
                    Spacer(minLength: 0)
                }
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

extension Screen {
    private var empty: String {
        if d.search != nil { return d.searchTitle == "Sign-in mail" ? "No sign-in mail in the last 30 minutes." : "Gmail found nothing." }
        return "Nothing here."
    }
}

/// An empty inbox or quiet view: the cover, smaller. The inbox gets its word on the swipe,
/// a gated view the time of its next delivery.
private struct Rest: View {
    @ObservedObject var d: Desk

    var body: some View {
        let gated = d.box.gated
        let word = gated ? ahead(Delivery.next(Date())) : "Inbox zero"
        VStack(spacing: 14) {
            Text(word).font(Theme.sans(26)).tracking(26 * -0.017).foregroundStyle(Theme.ink)
                .padding(.leading, 14).padding(.trailing, 24)
                .background {
                    ZStack {
                        Swipe(seed: word).fill(Theme.marker)
                        Swipe(seed: word, pools: true).fill(Theme.marker.opacity(0.6))
                    }
                    .offset(y: 3)
                }
                .overlay(alignment: .trailing) { PlaneMark().frame(width: 24, height: 24).offset(x: 12, y: -6) }
            Text(gated ? "Next delivery, or ⌘R for one now." : "Emailer Mini dots when mail comes.")
                .font(Theme.sans(13)).foregroundStyle(Theme.soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 90)
        .accessibilityElement(children: .combine)
    }
}

/// Until the first read arrives: the name on a stroke of the highlighter, and what is being read.
/// Emailer on its swipe, with one line under it: while the inbox loads, and as the cover.
private struct Loading: View {
    let line: String

    var body: some View {
        VStack(spacing: 18) {
            // The plane flies off the end of the stroke, as if it drew it.
            Text("Emailer").font(Theme.bold(48)).tracking(-1).foregroundStyle(Theme.ink)
                .padding(.leading, 30).padding(.trailing, 40)
                .background {
                    ZStack {
                        Swipe(seed: "emailer").fill(Theme.marker)
                        Swipe(seed: "emailer", pools: true).fill(Theme.marker.opacity(0.6))
                    }
                    .offset(y: 6)
                }
                .overlay(alignment: .trailing) { PlaneMark().frame(width: 44, height: 44).offset(x: 20, y: -9) }
            Text(line).font(Theme.sans(13)).foregroundStyle(Theme.soft)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
        .accessibilityElement(children: .combine)
    }
}

/// Emailer's paper plane in two layers: ink that follows the theme, and an orange body like the app icon.
private struct PlaneMark: View {
    private static let ink = load("plane-ink"), tint = load("plane-tint")

    private static func load(_ name: String) -> NSImage? {
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/\(name).svg").standardized
        return NSImage(contentsOf: Bundle.main.url(forResource: name, withExtension: "svg") ?? dev)
    }

    var body: some View {
        ZStack {
            if let t = Self.tint { Image(nsImage: t).renderingMode(.template).resizable().foregroundStyle(Theme.plane) }
            if let i = Self.ink { Image(nsImage: i).renderingMode(.template).resizable().foregroundStyle(Theme.ink) }
        }
        .accessibilityHidden(true)
    }
}

/// The headline names the view and opens the others. The quiet group sits apart, without counts,
/// and a gated view says when it was last delivered.
private struct ViewMenu: View {
    @ObservedObject var d: Desk
    var pad: CGFloat = Theme.margin

    var body: some View {
        Menu {
            ForEach(Box.allCases, id: \.self) { b in
                Button("\(b.title)    G \(b.key.uppercased())") { d.go(b) }
                if b == .inbox { Divider() }
            }
        } label: {
            Headline(text: d.search != nil ? d.searchTitle : d.box.title,
                     side: d.search != nil ? "Search" : d.box.gated ? "Delivered \(when(d.delivered))" : "",
                     selectable: false, pad: pad)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .focusEffectDisabled()
        .focusable(false)
        .accessibilityLabel("\(d.box.title), choose another view")
    }
}

private struct Rows: View {
    @ObservedObject var d: Desk
    let wide: Bool
    let pad: CGFloat
    @State private var hover: String?

    var body: some View {
        let now = Date()
        let groups = d.rows.map { dayGroup($0.at, now: now) }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(d.rows.enumerated()), id: \.element.id) { i, c in
                        if i == 0 || groups[i] != groups[i - 1] {
                            Text(groups[i])
                                .font(Theme.sans(12))
                                .foregroundStyle(Theme.soft.opacity(0.75))
                                .offset(y: Theme.drop(12))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.top, i == 0 ? 4 : 22)
                                .padding(.bottom, 6)
                        }
                        Row(c: c, me: d.mine, selected: i == d.sel, hovered: hover == c.id, wide: wide)
                            .onHover { hover = $0 ? c.id : (hover == c.id ? nil : hover) }
                            .onTapGesture {
                                d.select(i)
                                d.open()
                            }
                            .accessibilityAction { d.select(i); d.open() }
                            .accessibilityAction(named: "Archive") { d.select(i); d.act(.archive) }
                            .accessibilityAction(named: "Trash") { d.select(i); d.act(.trash) }
                            .id(c.id)
                    }
                }
                .padding(.horizontal, pad - 12)
                .padding(.vertical, 12)
                .background(QuietScroller())
            }
            .onChange(of: d.sel) { _, i in
                if d.rows.indices.contains(i) { proxy.scrollTo(d.rows[i].id) }
            }
        }
    }
}

/// Senders, subject, a quiet snippet on wide windows, a star when there is one, and when.
/// The selected thread sits on a highlighter swipe; unread ones get ink text and a dot in the margin.
private struct Row: View {
    let c: Conversation
    let me: Set<String>
    let selected: Bool
    let hovered: Bool
    let wide: Bool

    var body: some View {
        let active = selected || c.unread
        let snip = wide ? (c.letters.last.map(Page.preview) ?? "") : ""
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(c.senders(me: me))
                    .foregroundStyle(active ? Theme.ink : Theme.soft)
                    .frame(width: wide ? 172 : 150, alignment: .leading)
                Text(c.subject.isEmpty ? "(no subject)" : c.subject)
                    .foregroundStyle(active ? Theme.ink : Theme.soft)
                    .layoutPriority(1)
            }
            .background {
                if selected {
                    ZStack {
                        Swipe(seed: c.id).fill(Theme.marker)
                        Swipe(seed: c.id, pools: true).fill(Theme.marker.opacity(0.6))
                    }
                    .offset(y: -Theme.drop(15))
                }
            }
            if !snip.isEmpty {
                Text("—  \(snip)")
                    .font(Theme.sans(14))
                    .foregroundStyle(Theme.soft.opacity(active ? 0.85 : 0.65))
                    .padding(.leading, 4)
            }
            Spacer(minLength: 16)
            if c.starred { Text("★").font(.system(size: 11)).foregroundStyle(selected ? Theme.ink : Theme.soft).accessibilityLabel("Starred") }
            Text(when(c.at)).font(Theme.sans(12)).foregroundStyle(selected ? Theme.ink : Theme.soft).fixedSize()
        }
        .font(Theme.sans(15))
        .lineLimit(1)
        .offset(y: Theme.drop(15))
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.sel).opacity(hovered && !selected ? 0.5 : 0))
        .overlay(alignment: .leading) {
            if c.unread { Circle().fill(Theme.ink).frame(width: 6, height: 6).offset(x: -10).accessibilityLabel("Unread") }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// The subject, the reply box unless it sits beside, and the thread. Centered on wide windows.
private struct ThreadView: View {
    @ObservedObject var d: Desk
    let beside: Bool

    var body: some View {
        if let c = d.current {
            VStack(spacing: 0) {
                Headline(text: c.subject.isEmpty ? "(no subject)" : c.subject, size: 22)
                    .frame(maxWidth: Beside.reader, alignment: .leading)
                    .frame(maxWidth: .infinity)
                // Keep the shared web view mounted as the reply moves beside the thread.
                GeometryReader { g in
                    VStack(spacing: 0) {
                        if let r = d.reply, !beside {
                            Composer(c: d, d: r, isReply: true, cap: g.size.height * 0.75, sheet: true)
                                .padding(.top, 6)
                        }
                        MailWeb(html: Mailroom.page(c, me: d.mine, flip: d.flipped == c.id, pick: d.pickedHere),
                                remote: d.showsImages(c), expand: d.expand, focus: d.reply == nil)
                            .padding(.top, d.reply != nil && !beside ? 14 : 12)
                    }
                }
            }
        }
    }
}

/// The thread in the one shared web view. With `focus` it takes the keyboard, so arrows and Space scroll it.
private struct MailWeb: NSViewRepresentable {
    let html: String
    let remote: Bool
    let expand: Int
    let focus: Bool

    func makeNSView(context: Context) -> WKWebView { Mailroom.web }

    func updateNSView(_ w: WKWebView, context: Context) {
        Mailroom.show(html, remote: remote)
        if expand != Mailroom.expanded {
            Mailroom.expanded = expand
            w.evaluateJavaScript(Page.expandAll, in: nil, in: .defaultClient)
        }
        if focus { DispatchQueue.main.async { w.window?.makeFirstResponder(w) } }
    }
}

/// One web view for every thread, made at launch, because the first one costs about a fifth of a second.
/// Page scripts are off, remote content is blocked (tracking pixels included) unless asked for, and links
/// open in the browser. Nothing shows until the block is in place.
@MainActor
enum Mailroom {
    static var expanded = 0
    /// A click on an address in the page.
    static var onMail: ((Mailto) -> Void)?
    /// A click on a file name in the page.
    static var onFile: ((String, Int) -> Void)?
    private static var shown = ""
    private static var remote = false
    private static var pending: (String, Bool)?
    private static var block: WKContentRuleList?
    private static let delegate = Delegate()
    private static var memo: (c: Conversation, me: Set<String>, flip: Bool, pick: String?, html: String)?

    /// The thread's page, built again only when the thread or its view changes. SwiftUI asks on every change to Desk,
    /// palette keystrokes included, and a newsletter's page costs milliseconds to build.
    static func page(_ c: Conversation, me: Set<String>, flip: Bool, pick: String?) -> String {
        if let m = memo, m.c == c, m.me == me, m.flip == flip, m.pick == pick { return m.html }
        let html = Page.html(c, me: me, flip: flip, pick: pick)
        memo = (c, me, flip, pick, html)
        return html
    }

    static let web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = delegate
        w.underPageBackgroundColor = Theme.bodyNS
        return w
    }()

    static func warm() {
        _ = web
        Task {
            let rule = #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#
            guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "emailer.remote", encodedContentRuleList: rule) else { return }
            web.configuration.userContentController.add(list)
            block = list
            if let (h, r) = pending { show(h, remote: r) }
        }
    }

    /// Loads the page, with or without remote content. Unchanged, it stays as it is.
    static func show(_ html: String, remote r: Bool) {
        guard let block else { return pending = (html, r) }
        guard html != shown || r != remote else { return }
        if r != remote {
            r ? web.configuration.userContentController.remove(block) : web.configuration.userContentController.add(block)
            remote = r
        }
        shown = html
        pending = nil
        web.loadHTMLString(html, baseURL: nil)
    }

    /// The view only ever shows the page Emailer hands it. Clicked web links go to the browser; forms,
    /// redirects and everything else that would leave the page are cancelled.
    private final class Delegate: NSObject, WKNavigationDelegate {

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Web and mail links only, so a mail can't open a file or start an app.
            if action.navigationType == .linkActivated, let url = action.request.url {
                if let m = Mailto(url) { await MainActor.run { Mailroom.onMail?(m) } }
                if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
            }
            // A clicked file name in the page, as emailer-file:<message>/<index>. A frame in a mail can't open one.
            if action.navigationType == .linkActivated, let url = action.request.url, url.scheme == "emailer-file" {
                let p = url.absoluteString.dropFirst("emailer-file:".count).split(separator: "/")
                if p.count == 2, let i = Int(p[1]) { await MainActor.run { Mailroom.onFile?(String(p[0]), i) } }
            }
            return action.request.url?.scheme == "about" ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(Page.finish, in: nil, in: .defaultClient)
        }
    }
}

/// The keys the screen takes, printed. The footer is the manual.
/// The cover's keys: everything that doesn't show mail, and esc for the inbox.
private struct CoverFooter: View {
    @ObservedObject var d: Desk
    var pad: CGFloat = Theme.margin

    var body: some View {
        HStack(spacing: 16) {
            Hint(key: "C", label: "New mail") { d.newMail() }
            Hint(key: "/", label: "Search") { d.openPalette(find: true) }
            Hint(key: "⌘L", label: "Sign-in mail") { d.signInMail() }
            Hint(key: "?", label: "Keys") { d.onKeys?() }
            Spacer(minLength: 0)
            Hint(key: "esc", label: "Inbox") { d.uncover() }
        }
        .padding(.horizontal, pad)
        .frame(height: 68)
    }
}

private struct Footer: View {
    @ObservedObject var d: Desk
    var pad: CGFloat = Theme.margin

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(inline: true)
            VStack(spacing: 0) {
                row(inline: false)
                if d.phase == .ready, d.mode == .read, let c = d.current {
                    ViewThatFits(in: .horizontal) {
                        messageKeys(c)
                        if c.letters.contains(where: \.bulk) {
                            HStack(spacing: 12) { images(c); unsubscribe }
                        }
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
        }
        .padding(.horizontal, pad)
        .frame(height: 68)
    }

    private func row(inline: Bool) -> some View {
        HStack(spacing: inline ? 16 : 12) {
            if d.phase == .ready, let c = d.current {
                if d.mode == .read { Hint(key: "U", label: "Back") { d.back() } } else { Hint(key: "↵", label: "Open") { d.open() } }
                Hint(key: "E", label: d.archives ? "Archive" : d.box == .starred ? "Unstar" : "Remove") { d.act(.archive) }
                    .help(d.archives ? "Mark read and archive" : "Mark read and take it out of \(d.box.title)")
                Hint(key: "#", label: "Trash") { d.act(.trash) }
                Hint(key: "S", label: c.starred ? "Unstar" : "Star") { d.act(.star) }
                if inline, d.mode == .read { messageKeys(c) }
            }
            Spacer(minLength: 0)
            if d.phase == .ready, d.loaded {
                if d.mode == .read {
                    Hint(key: "R", label: "Reply") { d.startReply(all: false) }
                    Hint(key: "A", label: "Reply all") { d.startReply(all: true) }
                    Hint(key: "F", label: "Forward") { d.startForward() }
                } else if d.mode == .list, d.search != nil {
                    Hint(key: "Z", label: "Undo") { d.undo() }
                    Hint(key: "esc", label: "Back to \(d.box.title)") { d.endSearch() }
                } else if d.mode == .list {
                    Hint(key: "Z", label: "Undo") { d.undo() }
                    if d.box == .inbox { Hint(key: "C", label: "Compose") { d.newMail() } }
                    if d.box.gated { Hint(key: "⌘R", label: "Deliver") { d.deliverNow() }.help("Deliver bulk, newsletter and spammy now") }
                    if d.box != .inbox, !d.rows.isEmpty { Hint(key: "⌘⌫", label: "Trash all") { d.trashAll() } }
                    Hint(key: "⌘K", label: "More") { d.openPalette() }.help("Every command, and Gmail search")
                }
            }
        }
    }

    private func messageKeys(_ c: Conversation) -> some View {
        let bulk = c.letters.contains(where: \.bulk)
        return HStack(spacing: 12) {
            if !d.archives || d.search != nil { Hint(key: "M", label: "Inbox") { d.act(.inbox) }.help("Move to the inbox") }
            if c.letters.count > 1 { Hint(key: "N P", label: "Pick mail") { d.pick(1) }.help("N and P pick a mail in the thread to reply to or forward") }
            Hint(key: "⇧U", label: "Unread") { d.act(.unread) }
            images(c)
            if c.letters.contains(where: { $0.html != nil && $0.text != nil }) {
                Hint(key: "H", label: d.flipped == c.id ? "As chosen" : "Text/HTML") { d.toggleView() }
                    .help("Show the other version of this mail")
            }
            if bulk { unsubscribe }
            if !d.files.isEmpty { Hint(key: "Space", label: "Files") { d.peek() }.help("⌘S in Quick Look saves the file showing") }
        }
    }

    @ViewBuilder private func images(_ c: Conversation) -> some View {
        if c.letters.contains(where: { $0.html != nil }) {
            Hint(key: "I", label: d.showsImages(c) ? "No images" : "Images") { d.toggleImages() }
        }
    }

    private var unsubscribe: some View {
        Hint(key: "X", label: "Unsubscribe") { d.unsubscribe() }.help("Press twice to review an unsubscribe request")
    }
}

/// New mail in its own window: centered writing column with labels hung in the left margin.
struct NewMail: View {
    @ObservedObject var c: Desk
    @ObservedObject var d: Draft

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Headline(text: "New mail", size: 22, pad: Theme.margin + Composer.axis(isReply: false))
                Composer(c: c, d: d, isReply: false)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ComposerBar(c: c, d: d, isReply: false)
        }
        .padding(.top, 28)
        .background(Theme.body)
        .ignoresSafeArea()
    }
}
