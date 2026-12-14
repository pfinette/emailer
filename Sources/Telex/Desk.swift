import AppKit
import Foundation

// The desk: the Gmail connection, the inbox in memory, the thread open on
// screen, the reply being written, and what Z can undo. Every action changes the
// screen at once and tells Gmail after. A failed call puts things back.

enum Act { case archive, trash, star, unread }

@MainActor
final class Desk: ObservableObject {
    enum Phase { case starting, needClient, needSignIn, signingIn, ready }
    enum Mode { case list, read, reply }

    @Published private(set) var phase = Phase.starting
    @Published private(set) var rows: [Conversation] = []
    @Published private(set) var sel = 0
    @Published private(set) var mode = Mode.list
    @Published private(set) var reply: Draft?
    /// A short message at the top right, gone after a few seconds.
    @Published private(set) var notice: String?
    @Published private(set) var error: String?
    /// True after the first read of the inbox, so an empty list means an empty inbox.
    @Published private(set) var loaded = false
    /// Goes up on ";", so the open page expands every mail.
    @Published private(set) var expand = 0

    let demo = ProcessInfo.processInfo.environment["TELEX_DEMO"] != nil
    let book: Book
    private(set) var email = ""
    /// The account and its send-as addresses, lowercased: "me" in the list, "you" in a thread, never in reply all.
    @Published private(set) var mine: Set<String> = []
    /// Each of those addresses with the name it sends under.
    private var aliases: [String: String] = [:]
    /// The thread whose remote images are showing, after I.
    @Published private(set) var images: String?
    private var gmail: Gmail?
    private var undos: [(act: Act, c: Conversation, at: Int)] = []
    /// Calls to Gmail not yet answered, and a count of every one started. A refresh that
    /// overlaps a write is dropped, so it can't put back what you just archived.
    private var writing = 0
    private var writes = 0
    private var refreshing = false
    private var timer: Timer?

    var current: Conversation? { rows.indices.contains(sel) ? rows[sel] : nil }
    var people: [Person] { book.people }

    init() {
        book = Book(demo: demo)
        connect()
        book.load(ask: false)
        // Only while Telex is in front. In the background it shows nothing, so it asks Gmail nothing.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in if NSApp.isActive { self?.refresh() } }
        }
        timer?.tolerance = 10
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.refresh() }
        }
    }

    private func connect() {
        if demo {
            email = "me@example.org"
            mine = [email]
            phase = .ready
            rows = Self.demoRows(Date())
            loaded = true
        } else if let client = OAuthClient.load() {
            gmail = Gmail.stored(client)
            phase = gmail == nil ? .needSignIn : .ready
            refresh()
        } else {
            phase = .needClient
        }
    }

    func signIn() {
        guard !demo, let client = OAuthClient.load() else { return phase = .needClient }
        phase = .signingIn
        Task {
            do {
                gmail = try await Gmail.signIn(client)
                phase = .ready
                error = nil
                refresh()
            } catch {
                phase = .needSignIn
                self.error = Self.describe(error)
            }
        }
    }

    // MARK: Inbox

    /// Lists the inbox and reads only the threads that changed since last time.
    func refresh() {
        guard phase == .ready, let gmail, !refreshing else { return }
        refreshing = true
        let started = writes
        Task {
            defer { refreshing = false }
            do {
                email = try await gmail.me()
                if aliases.isEmpty {
                    aliases = (try? await gmail.addresses()) ?? [email.lowercased(): ""]
                    mine = Set(aliases.keys)
                }
                let list = try await gmail.inbox()
                let known = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let fresh = try await gmail.threads(list.filter { known[$0.id]?.history != $0.history }.map(\.id))
                guard writing == 0, started == writes else { return retry() }
                let all = known.merging(fresh.map { ($0.id, $0) }) { _, new in new }
                var next = list.compactMap { all[$0.id] }
                // The open thread stays while you're in it, even when it left the inbox elsewhere.
                if mode != .list, let open = current, !next.contains(where: { $0.id == open.id }) {
                    next.insert(open, at: min(sel, next.count))
                }
                show(next)
                loaded = true
                error = nil
            } catch Fail.auth {
                signOut()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    private func retry() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            refresh()
        }
    }

    /// New rows, with the selection kept on the same thread.
    private func show(_ next: [Conversation]) {
        let id = current?.id
        rows = next
        sel = next.firstIndex { $0.id == id } ?? min(sel, max(next.count - 1, 0))
    }

    // MARK: Moving and reading

    func move(_ step: Int) {
        sel = min(max(sel + step, 0), max(rows.count - 1, 0))
        if mode == .read { markRead() }
    }

    func select(_ i: Int) {
        guard rows.indices.contains(i) else { return }
        sel = i
    }

    func open() {
        guard current != nil else { return }
        mode = .read
        markRead()
    }

    func back() {
        if mode == .read { mode = .list }
    }

    /// I shows the open thread's remote images, or hides them again. They stay off for every other thread.
    func toggleImages() {
        guard mode != .list, let c = current else { return }
        images = images == c.id ? nil : c.id
    }

    func expandAll() {
        if mode == .read { expand += 1 }
    }

    private func markRead() {
        guard let c = current, c.unread else { return }
        rows[sel].label("UNREAD", false)
        write("Not marked read") { try await $0.modify(c.id, remove: ["UNREAD"]) }
    }

    // MARK: Acting

    /// E, #, S and ⇧U. Archive and trash take the thread off the list and open the next one; both mark it read.
    func act(_ a: Act) {
        guard let c = current, mode != .reply else { return }
        let i = sel
        undos.append((a, c, i))
        switch a {
        case .archive, .trash:
            rows.remove(at: i)
            sel = min(i, max(rows.count - 1, 0))
            if rows.isEmpty { mode = .list } else if mode == .read { markRead() }
            flash(a == .archive ? "Archived. Z undoes it." : "Trashed. Z undoes it.")
        case .star:
            rows[i].label("STARRED", !c.starred)
        case .unread:
            rows[i].label("UNREAD", true)
            mode = .list
        }
        let failed = switch a {
        case .archive: "Not archived"
        case .trash: "Not trashed"
        case .star: "Star not changed"
        case .unread: "Not marked unread"
        }
        write(failed, putBack: (c, i)) { g in
            switch a {
            case .archive: try await g.modify(c.id, remove: ["INBOX", "UNREAD"])
            case .trash:
                try await g.modify(c.id, remove: ["UNREAD"])
                try await g.trash(c.id)
            case .star: try await g.modify(c.id, add: c.starred ? [] : ["STARRED"], remove: c.starred ? ["STARRED"] : [])
            case .unread: try await g.modify(c.id, add: ["UNREAD"])
            }
        }
    }

    /// Z puts back the last action, as far back as this session goes.
    func undo() {
        guard mode != .reply else { return }
        guard let u = undos.popLast() else { return flash("Nothing to undo") }
        let (a, c, i) = u
        put(c, at: i)
        sel = rows.firstIndex { $0.id == c.id } ?? sel
        flash("Undone")
        let back = c.unread ? ["INBOX", "UNREAD"] : ["INBOX"]
        write("Not undone") { g in
            switch a {
            case .archive: try await g.modify(c.id, add: back)
            case .trash:
                try await g.trash(c.id, undo: true)
                try await g.modify(c.id, add: back)
            case .star: try await g.modify(c.id, add: c.starred ? ["STARRED"] : [], remove: c.starred ? [] : ["STARRED"])
            case .unread: if !c.unread { try await g.modify(c.id, remove: ["UNREAD"]) }
            }
        }
    }

    /// Puts a thread back as it was: in its row if it's still listed, at its old place if not.
    private func put(_ c: Conversation, at i: Int) {
        if let j = rows.firstIndex(where: { $0.id == c.id }) {
            rows[j] = c
        } else {
            let keep = current?.id
            rows.insert(c, at: min(i, rows.count))
            sel = rows.firstIndex { $0.id == keep } ?? sel
        }
    }

    /// Runs one change on Gmail. On failure it puts `putBack` where it was, says `failed`, and reads the inbox again.
    private func write(_ failed: String, putBack: (Conversation, Int)? = nil, _ call: @escaping @Sendable (Gmail) async throws -> Void) {
        writes += 1
        guard let gmail else { return }
        writing += 1
        Task {
            defer { writing -= 1 }
            do {
                try await call(gmail)
            } catch Fail.auth {
                signOut()
            } catch {
                if let p = putBack { put(p.0, at: p.1) }
                flash("\(failed). \(firstLine(Self.describe(error)))")
                retry()
            }
        }
    }

    // MARK: Replying

    /// R answers the newest mail's sender, A everyone on it. The newest mail is the one quoted.
    func startReply(all: Bool) {
        guard let c = current, let l = c.letters.last, mode != .reply else { return }
        guard !email.isEmpty else { return flash("Still connecting to Gmail") }
        // A reply to my own mail, from any of my addresses, goes to the people it went to.
        var skip = notMine()
        if l.labels.contains("SENT") { addresses(l.from).forEach { skip.insert($0.email.lowercased()) } }
        var r: (to: [Address], cc: [Address]) = all ? replyAll(l, notMe: skip) : (replyOne(l, notMe: skip), [])
        if r.to.isEmpty { r.to = replyOne(l, notMe: skip) }
        guard !r.to.isEmpty else { return flash("No one to reply to") }
        book.load(ask: true)
        let d = Draft()
        d.to = r.to.map(\.display).joined(separator: ", ")
        d.cc = r.cc.map(\.display).joined(separator: ", ")
        d.subject = l.subject.lowercased().hasPrefix("re:") ? l.subject : "Re: \(l.subject)"
        d.parent = .init(id: l.id, thread: c.id, messageID: l.messageID, references: l.references)
        d.quote = Quote(l)
        d.from = replyFrom(l, aliases: aliases, account: email)
        d.signOff = Self.signOff()
        reply = d
        mode = .reply
        markRead()
    }

    /// Esc: the first press on a draft with text arms, the second discards.
    func discard(_ d: Draft) {
        guard d.mayDiscard() else { return }
        reply = nil
        mode = current == nil ? .list : .read
    }

    /// Optimistic: the draft goes at once and comes back, with the reason, only if Gmail refuses it.
    /// The thread stays in the inbox.
    func send(_ d: Draft) {
        let to = addresses(d.to)
        let cc = addresses(d.cc)
        let bcc = addresses(d.bcc)
        guard !to.isEmpty else { d.error = "Add someone to send to"; return }
        guard (to + cc + bcc).allSatisfy({ !$0.email.isEmpty }) else { d.error = "Check the addresses"; return }
        let raw = Outgoing.mime(to: to, cc: cc, bcc: bcc, from: d.from, subject: d.subject, body: d.body, signOff: d.signOff, quote: d.quote,
                                inReplyTo: d.parent?.messageID ?? "", references: d.parent?.references ?? "")
        let copy = d.copy()
        reply = nil
        mode = current == nil ? .list : .read
        if demo { return print(raw) }
        guard let gmail else { return }
        Task {
            do {
                try await gmail.send(raw, thread: copy.parent?.thread)
                refresh()
            } catch {
                if let i = rows.firstIndex(where: { $0.id == copy.parent?.thread }) { sel = i }
                copy.error = "Not sent. \(Self.describe(error))"
                // shortcut: replaces a reply started in the second the send took; keep both if that ever bites.
                reply = copy
                mode = .reply
                if case Fail.auth = error { signOut() }
            }
        }
    }

    /// The account and not-me.txt, read when a draft opens.
    private func notMine() -> Set<String> {
        notMe(account: email, file: demo ? "" : (try? String(contentsOf: Paths.notMe, encoding: .utf8)) ?? "").union(mine)
    }

    private static func signOff() -> [String] {
        Outgoing.signOff((try? String(contentsOf: Paths.signature, encoding: .utf8)) ?? "")
    }

    // MARK: Plumbing

    func flash(_ s: String) {
        notice = s
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == s { notice = nil }
        }
    }

    private func signOut() {
        Keychain.delete()
        gmail = nil
        phase = .needSignIn
    }

    private static func describe(_ e: Error) -> String {
        switch e {
        case Fail.auth: "Sign in again."
        case Fail.other(let s): s
        case Gmail.Status.code(let c, let body): "Gmail error \(c)\n\(body)"
        case Gmail.Status.busy: "Gmail is busy. Try again in a minute."
        default: e.localizedDescription
        }
    }

    /// TELEX_DEMO=1 shows these and talks to no one.
    private static func demoRows(_ now: Date) -> [Conversation] {
        func letter(_ id: String, _ from: String, _ subject: String, _ ago: Double, unread: Bool = false, text: String? = nil, html: String? = nil) -> Letter {
            var l = Letter()
            l.id = id
            l.from = from
            l.to = "Me <me@example.org>"
            l.subject = subject
            l.at = now.addingTimeInterval(-ago * 60)
            l.messageID = "<\(id)@example.com>"
            l.text = text
            l.html = html
            l.snippet = String((text ?? "A newsletter").prefix(120)).replacingOccurrences(of: "\n", with: " ")
            l.labels = unread ? ["INBOX", "UNREAD"] : ["INBOX"]
            return l
        }
        let lena = "Lena Hoffmann <lena.hoffmann@esade.edu>"
        var first = letter("d1a", lena, "ESADE masterclass dates for March", 180,
                           text: "Hi Pascal,\n\nESADE confirmed two slots: Tuesday 17 March or Thursday 19 March, 9:00 to 13:00 in the Pedralbes auditorium.\n\nWhich day works for you?\n\nLena")
        first.cc = "Ana Ruiz <ana.ruiz@esade.edu>"
        let mine = letter("d1b", "Me <me@example.org>", "Re: ESADE masterclass dates for March", 120,
                          text: "Thursday works. Can we start at 9:30?\n\nOn Mon, Dec 14, 2026 at 9:00 AM Lena Hoffmann <lena.hoffmann@esade.edu>\nwrote:\n> Hi Pascal,\n>\n> ESADE confirmed two slots.")
        var last = letter("d1c", lena, "Re: ESADE masterclass dates for March", 25, unread: true,
                          text: "9:30 is fine. Marc books the room today and sends the reading list to the 42 participants. Details at https://www.esade.edu/en.\n\nLena\n\nOn Mon, Dec 14, 2026 at 11:00 AM Me <me@example.org> wrote:\n> Thursday works. Can we start at 9:30?")
        last.attachments = ["agenda-march.pdf"]
        var stats = letter("d2", "Substack <no-reply@substack.com>", "Your weekly stats for radical Briefing", 300,
                           html: "<html><head><style>body{font-family:Georgia,serif}</style></head><body><div style=\"max-width:560px;margin:auto\"><h2>Your week on radical Briefing</h2><p>You gained <b>214</b> subscribers.</p><p><a href=\"https://substack.com\">See your dashboard</a></p><img src=\"https://example.com/pixel.gif\" width=1 height=1></div></body></html>")
        stats.labels.insert("STARRED")
        return [
            Conversation(id: "t1", history: "1", letters: [first, mine, last]),
            Conversation(id: "t2", history: "1", letters: [letter("d3", "Marc Schröder <marc@example.com>", "Quick question about the OUTLEARN foreword", 60, unread: true, text: "Do you have ten minutes this week?")]),
            Conversation(id: "t3", history: "1", letters: [stats]),
            Conversation(id: "t4", history: "1", letters: [letter("d4", "Berkeley Haas <events@haas.berkeley.edu>", "Speaker logistics and parking", 60 * 26, text: "Parking is in lot C.")]),
            Conversation(id: "t5", history: "1", letters: [letter("d5", "United Airlines <united@news.united.com>", "Your trip to SFO is coming up", 60 * 24 * 4, text: "Check in opens tomorrow.")]),
        ]
    }

    /// For screenshots: TELEX_DEMO=read opens the first thread, =reply replies to it, =html opens the newsletter, =images with its images.
    func demoStart() {
        switch ProcessInfo.processInfo.environment["TELEX_DEMO"] {
        case "read": open()
        case "html": select(2); open()
        case "images": select(2); open(); toggleImages()
        case "reply": open(); startReply(all: true); reply?.body = "Perfect, see you on **Thursday**.\n\n- Marc, please send me the list too."
        default: break
        }
    }
}

/// What an error says before its details, short enough for one line.
func firstLine(_ s: String) -> String { String(s.prefix { !$0.isNewline }) }
