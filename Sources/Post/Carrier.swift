import AppKit
import Foundation

// The mail carrier: the schedule, the Gmail connection, the round on screen,
// and the reader and drafts. A 30-second timer and the wake notification check
// whether a round is due.

/// What survives a restart, in ~/.config/post/state.json. The Rust build wrote the same shape.
struct Saved: Codable {
    /// The last round, in epoch seconds. The next one asks for mail after it.
    var last: Int64
    var every: Int
    var early_day: String
    var early: Int
    /// Ids the last round's search listed. Rounds overlap, and these keep the overlap from showing mail twice.
    var seen: [String]?
    /// The round on screen, so a quit or an update mid-round doesn't lose what is left of it.
    var rows: [Mail]?
}

/// Gmail's search can lag behind delivery by a few seconds. Each round looks this far back past
/// the last one, so mail that landed just before a round but wasn't searchable yet still shows.
private let overlap: TimeInterval = 600

enum Act { case open, archive, trash, keep }

/// Removes the `gone` ids and keeps the selection on the same mail when it survives.
func prune(_ rows: [Mail], sel: Int, gone: Set<String>) -> ([Mail], Int) {
    let current = rows.indices.contains(sel) ? rows[sel].id : nil
    let kept = rows.filter { !gone.contains($0.id) }
    return (kept, kept.firstIndex { $0.id == current } ?? min(sel, max(kept.count - 1, 0)))
}

/// Puts a round's new mail above `rows`, skipping mail already there, and keeps the selection on the same mail.
func merge(_ rows: [Mail], sel: Int, fresh: [Mail]) -> ([Mail], Int) {
    let new = fresh.filter { m in !rows.contains { $0.id == m.id } }
    return (new + rows, rows.isEmpty ? 0 : sel + new.count)
}

/// Puts `mail` back at `at` and keeps the selection on the same mail.
func restore(_ rows: [Mail], sel: Int, mail: Mail, at: Int) -> ([Mail], Int) {
    let at = min(at, rows.count)
    var out = rows
    out.insert(mail, at: at)
    return (out, !rows.isEmpty && sel >= at ? sel + 1 : sel)
}

/// What an error says before its details, short enough for one line.
func firstLine(_ s: String) -> String { String(s.prefix { !$0.isNewline }) }

@MainActor
final class Carrier: ObservableObject {
    enum Phase { case starting, needClient, needSignIn, signingIn, ready }
    enum Mode { case list, read, reply }

    @Published private(set) var phase = Phase.starting
    @Published private(set) var rows: [Mail] = [] {
        didSet {
            saved.rows = rows
            save()
            if rows.isEmpty && mode == .read { mode = .list }
        }
    }
    @Published var sel = 0
    @Published var mode = Mode.list
    /// Bodies of the mail on screen, in memory only.
    @Published private(set) var letters: [String: Letter] = [:]
    /// Set while replying in the main window.
    @Published private(set) var reply: Draft?
    /// The New mail window's draft, shown while `composing`.
    let compose = Draft()
    @Published var composing = false
    /// A short message in the top bar, gone after a few seconds.
    @Published private(set) var notice: String?
    @Published private(set) var delivered: Date?
    @Published private(set) var saved: Saved
    @Published private(set) var error: String?
    /// The full window, opened from the menu bar. Hides again when Post loses focus.
    @Published var peek = false

    let demo = ProcessInfo.processInfo.environment["POST_DEMO"] != nil
    let book: Book
    /// Everyone Pascal has mailed, for To and Cc suggestions next to Contacts.
    let recipients: Recipients
    private(set) var email = ""
    private var gmail: Gmail?
    private var fetching = false
    private var checking = false
    private var loading = Set<String>()
    private var timer: Timer?

    /// Nothing to show: signed in, no round, and the window not asked for.
    var idle: Bool { phase == .ready && rows.isEmpty && !peek && reply == nil }
    var next: Date { Schedule.nextSlot(after: Date(timeIntervalSince1970: TimeInterval(saved.last)), every: saved.every) }
    var earlyToday: Int { saved.early_day == Self.today() ? saved.early : 0 }
    /// Where in the round you are, such as "1 of 7".
    var place: String { rows.isEmpty ? "" : "\(sel + 1) of \(rows.count)" }
    var current: Mail? { rows.indices.contains(sel) ? rows[sel] : nil }

    init() {
        let file = demo ? nil : (try? Data(contentsOf: Paths.state)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        saved = file ?? Saved(last: Int64(Date().timeIntervalSince1970) - 3600, every: 60, early_day: "", early: 0)
        book = Book(demo: demo)
        recipients = demo ? .demo() : Recipients(file: Paths.recipients)
        rows = saved.rows ?? []
        if !rows.isEmpty { delivered = Date(timeIntervalSince1970: TimeInterval(saved.last)) }
        connect()
        book.load(ask: false)
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
        // Lets macOS batch the wakeups. A round a few seconds late is fine.
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in
                self?.recheck()
                self?.tick()
            }
        }
        recheck()
        tick()
    }

    /// Drops rows on screen that were read, archived or deleted in Gmail. Runs at launch, on wake and on
    /// every tick. The mail open in the reader stays until you leave it. A failed check keeps every row.
    private func recheck() {
        guard phase == .ready, let gmail, !rows.isEmpty, !checking else { return }
        checking = true
        let ids = rows.map(\.id)
        Task {
            defer { checking = false }
            do {
                var gone = Set(ids).subtracting(try await gmail.stillUnread(ids))
                if mode != .list, let open = current?.id { gone.remove(open) }
                guard !gone.isEmpty else { return }
                (rows, sel) = prune(rows, sel: sel, gone: gone)
                gone.forEach { letters[$0] = nil }
            } catch Fail.auth {
                signOut()
            } catch {}
        }
    }

    private func connect() {
        if demo {
            email = "me@example.org"
            // POST_DEMO=signin shows the sign-in screen.
            phase = ProcessInfo.processInfo.environment["POST_DEMO"] == "signin" ? .needSignIn : .ready
        } else if let client = OAuthClient.load() {
            gmail = Gmail.stored(client)
            phase = gmail == nil ? .needSignIn : .ready
            if let gmail {
                Task {
                    email = (try? await gmail.me()) ?? email
                    syncRecipients()
                }
            }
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
                tick()
                syncRecipients()
            } catch {
                phase = .needSignIn
                self.error = Self.describe(error)
            }
        }
    }

    func tick() {
        if phase == .ready && Schedule.due(last: Date(timeIntervalSince1970: TimeInterval(saved.last)), now: Date(), every: saved.every) {
            deliver()
        } else {
            recheck()
        }
    }

    func fetchNow() {
        guard phase == .ready, !fetching else { return }
        saved.early = earlyToday + 1
        saved.early_day = Self.today()
        deliver()
    }

    /// Sign-in mail from the last 30 minutes, anywhere but Sent, Spam and Trash, opened in the reader.
    /// A code can't wait for the next round, and fetching one shouldn't open the inbox.
    func signInMail() {
        let since = Int(Date().timeIntervalSince1970) - 1800
        let q = "after:\(since) -in:sent {subject:code subject:verification subject:verify subject:\"sign in\" subject:\"sign-in\" subject:signin subject:\"log in\" subject:login subject:passcode subject:\"one-time\" subject:otp subject:\"magic link\"}"
        Task {
            do {
                let found: [Letter]
                if let gmail {
                    found = try await gmail.search(q).letters
                } else if demo {
                    found = [Self.demoCode()]
                } else {
                    return
                }
                peek = true
                guard let newest = found.first else { return flash("No sign-in mail in the last 30 minutes") }
                found.forEach { letters[$0.id] = $0 }
                (rows, sel) = merge(rows, sel: sel, fresh: found.map(Mail.init))
                sel = rows.firstIndex { $0.id == newest.id } ?? 0
                read()
            } catch Fail.auth {
                signOut()
            } catch {
                flash(Self.describe(error))
            }
        }
    }

    func setEvery(_ n: Int) {
        saved.every = n
        save()
        tick()
    }

    /// One round: unread inbox mail in [last - overlap, now), minus what the last round already listed.
    private func deliver() {
        guard !fetching else { return }
        fetching = true
        let now = Date()
        let after = Date(timeIntervalSince1970: TimeInterval(saved.last)).addingTimeInterval(-overlap)
        let skip = Set(saved.seen ?? [])
        Task {
            defer { fetching = false }
            do {
                let fresh: [Letter]
                if let gmail {
                    let round = try await gmail.unread(after: after, before: now, skip: skip)
                    fresh = round.letters
                    saved.seen = Array(round.listed)
                    email = await gmail.email
                } else if demo {
                    fresh = Self.demoLetters(now)
                } else {
                    return
                }
                saved.last = Int64(now.timeIntervalSince1970)
                save()
                error = nil
                syncRecipients()
                fresh.forEach { letters[$0.id] = $0 }
                land(fresh.map(Mail.init), at: now)
            } catch Fail.auth {
                signOut()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    private func land(_ mail: [Mail], at: Date) {
        // Newest stay on top, so a later round goes above what is left of the last.
        let before = rows.count
        (rows, sel) = merge(rows, sel: sel, fresh: mail)
        if rows.count > before || rows.isEmpty { delivered = at }
        // POST_DEMO=read, html, reply and compose open those screens, for screenshots.
        switch ProcessInfo.processInfo.environment["POST_DEMO"] {
        case "read": read()
        case "html": sel = 1; read()
        case "reply": read(); startReply(); reply?.body = "Hi Lena,\n\n**Thursday 19 March** works. Two things:\n\n- Can we start at 9:30? I land at 7:40.\n- Please send the participant list to Marc and me."
        case "compose": compose.signOff = Self.signOff(); composing = true
        case "code": signInMail()
        default: break
        }
    }

    func act(_ i: Int, _ act: Act) {
        guard rows.indices.contains(i) else { return }
        let m = rows.remove(at: i)
        letters[m.id] = nil
        switch act {
        case .open:
            var url = URLComponents(string: "https://mail.google.com/mail/")!
            url.queryItems = [.init(name: "authuser", value: email)]
            url.fragment = "all/\(m.thread)"
            if let u = url.url { NSWorkspace.shared.open(u) }
        case .archive, .trash:
            // A failed call puts the mail back, so it isn't left unread in Gmail where Post never shows it again.
            if let gmail {
                Task {
                    do {
                        try await act == .archive ? gmail.archive(m.id) : gmail.trash(m.id)
                    } catch Fail.auth {
                        signOut()
                    } catch {
                        (rows, sel) = restore(rows, sel: sel, mail: m, at: i)
                        flash(act == .archive ? "Not archived. It's back in the list." : "Not trashed. It's back in the list.")
                    }
                }
            }
        case .keep:
            break
        }
        sel = min(sel, max(rows.count - 1, 0))
        if mode == .read { fill() }
    }

    func keepAll() {
        rows = []
        letters = [:]
        reply = nil
        sel = 0
    }

    func move(_ step: Int) {
        sel = min(max(sel + step, 0), max(rows.count - 1, 0))
        if mode == .read { fill() }
    }

    // MARK: Reading

    func read() {
        guard current != nil else { return }
        mode = .read
        fill()
    }

    /// Mail restored from state.json after a restart has no body yet. Read it now.
    private func fill() {
        guard let m = current, letters[m.id] == nil, !loading.contains(m.id), let gmail else { return }
        loading.insert(m.id)
        Task {
            defer { loading.remove(m.id) }
            do { letters[m.id] = try await gmail.letter(m.id) } catch Fail.auth { signOut() } catch { self.error = Self.describe(error) }
        }
    }

    // MARK: Writing

    func startReply() {
        guard let m = current, let l = letters[m.id] else { return }
        guard !email.isEmpty else { return flash("Still connecting to Gmail") }
        let r = replyAll(l, notMe: notMine())
        guard !r.to.isEmpty else { return flash("No one to reply to") }
        let d = Draft()
        d.to = r.to.map(\.display).joined(separator: ", ")
        d.cc = r.cc.map(\.display).joined(separator: ", ")
        d.subject = l.subject.lowercased().hasPrefix("re:") ? l.subject : "Re: \(l.subject)"
        d.parent = .init(id: l.id, thread: l.thread, messageID: l.messageID, references: l.references)
        d.signOff = Self.signOff()
        reply = d
        mode = .reply
    }

    func newMail() {
        guard phase == .ready else { return }
        book.load(ask: true)
        _ = notMine()
        if !composing { compose.signOff = Self.signOff() }
        composing = true
    }

    /// Contacts and everyone Pascal has mailed, best first, without his own addresses.
    var people: [Person] { recipients.people(book) }

    /// The account and not-me.txt, read when a draft opens.
    private func notMine() -> Set<String> {
        let file = demo ? "" : (try? String(contentsOf: Paths.notMe, encoding: .utf8)) ?? ""
        let skip = notMe(account: email, file: file)
        recipients.skip = skip
        return skip
    }

    /// Updates the recipient index in the background, at launch, sign-in and after each round.
    /// The first run scans all of Sent, which takes about an hour.
    private func syncRecipients() {
        guard let gmail else { return }
        Task {
            do { try await recipients.sync(gmail) } catch Fail.auth { signOut() } catch {}
        }
    }

    private static func signOff() -> [String] {
        Outgoing.signOff((try? String(contentsOf: Paths.signature, encoding: .utf8)) ?? "")
    }

    /// Esc on a draft: the first press on one with text arms, the second discards.
    func discard(_ d: Draft) {
        guard d.mayDiscard() else { return }
        if d === reply {
            reply = nil
            mode = rows.isEmpty ? .list : .read
        } else {
            composing = false
            d.clear()
        }
    }

    /// Optimistic: the draft goes away at once and comes back in the New mail window only if Gmail refuses it.
    func send(_ d: Draft) {
        let to = addresses(d.to)
        let cc = addresses(d.cc)
        guard !to.isEmpty else { d.error = "Add someone to send to"; return }
        guard (to + cc).allSatisfy({ !$0.email.isEmpty }) else { d.error = "Check the addresses"; return }
        let raw = Outgoing.mime(to: to, cc: cc, subject: d.subject, body: d.body, signOff: d.signOff,
                                inReplyTo: d.parent?.messageID ?? "", references: d.parent?.references ?? "")
        let copy = d.copy()

        if d === reply {
            reply = nil
            mode = .read
            if let i = rows.firstIndex(where: { $0.id == d.parent?.id }) { act(i, .keep) }
        } else {
            composing = false
            d.clear()
        }

        let gmail = gmail
        let demo = demo
        Task {
            do {
                if demo {
                    print(raw)
                } else if let gmail {
                    try await gmail.send(raw, thread: copy.parent?.thread)
                    if let id = copy.parent?.id { try? await gmail.markRead(id) }
                } else {
                    throw Fail.other("Not signed in")
                }
            } catch {
                // shortcut: overwrites a New mail draft typed in the second the send took; keep both if that ever bites.
                compose.take(copy)
                compose.error = "Not sent. \(Self.describe(error))"
                composing = true
            }
        }
    }

    private func flash(_ s: String) {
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

    private func save() {
        guard !demo, let data = try? JSONEncoder().encode(saved) else { return }
        Paths.ensure()
        try? data.write(to: Paths.state, options: .atomic)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func today() -> String { dayFormat.string(from: Date()) }

    private static func describe(_ e: Error) -> String {
        switch e {
        case Fail.other(let s): s
        case Gmail.Status.code(let c, let body): "Gmail error \(c)\n\(body)"
        case Gmail.Status.busy: "Gmail is busy. Try again in a minute."
        default: e.localizedDescription
        }
    }

    private static func demoCode() -> Letter {
        var l = Letter()
        l.id = "demo-code"
        l.thread = "demo-code"
        l.from = "Example <no-reply@example.com>"
        l.subject = "Your sign-in code"
        l.to = "Me <me@example.org>"
        l.at = Date()
        l.text = "Your sign-in code is 482 913.\n\nIt expires in 10 minutes. If you didn't ask for it, ignore this mail."
        return l
    }

    /// `POST_DEMO=empty` delivers nothing, to show the quiet menu bar icon.
    private static func demoLetters(_ now: Date) -> [Letter] {
        if ProcessInfo.processInfo.environment["POST_DEMO"] == "empty" { return [] }
        let mail = [
            ("Lena Hoffmann <lena.hoffmann@esade.edu>", "Re: ESADE masterclass dates for March"),
            ("Substack <no-reply@substack.com>", "Your weekly stats for radical Briefing"),
            ("United Airlines <united@news.united.com>", "Your trip to SFO is coming up"),
            ("Marc Schröder <marc@example.com>", "Quick question about the OUTLEARN foreword"),
            ("Google Calendar <calendar-notification@google.com>", "Updated invitation: Board prep @ Tue 10am"),
            ("Patagonia <info@patagonia.com>", "The Black Friday sale ends tonight"),
            ("Berkeley Haas <events@haas.berkeley.edu>", "Speaker logistics and parking"),
        ]
        return mail.enumerated().map { i, m in
            var l = Letter()
            l.id = "demo-\(Int(now.timeIntervalSince1970))-\(i)"
            l.thread = "demo-\(i)"
            l.from = m.0
            l.subject = m.1
            l.to = "Me <me@example.org>, Marc Schröder <marc@example.com>"
            l.at = now.addingTimeInterval(Double(-240 * i))
            l.messageID = "<demo-\(i)@example.com>"
            if i == 0 {
                l.cc = "Ana Ruiz <ana.ruiz@esade.edu>"
                l.text = "Hi Pascal,\n\nThanks for the quick turnaround. ESADE confirmed two slots for the masterclass: Tuesday 17 March or Thursday 19 March, both 9:00 to 13:00 in the Pedralbes auditorium.\n\nMarc needs the final date by Friday so he can book the room and send the reading list to the 42 participants. The details are at https://www.esade.edu/en.\n\nWhich day works for you?\n\nLena"
                l.attachments = ["agenda-march.pdf", "campus-map.png"]
            } else if i == 1 {
                l.html = "<div style=\"font-family:Georgia,serif;max-width:560px;margin:auto\"><h2>Your week on radical Briefing</h2><p>You gained <b>214</b> subscribers this week.</p><p><a href=\"https://substack.com\">See your dashboard</a></p><img src=\"https://example.com/pixel.gif\" width=1 height=1></div>"
            } else {
                l.text = "A short note for the demo."
            }
            return l
        }
    }
}
