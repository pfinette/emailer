import AppKit
import Combine
import Foundation
import GmailKit
import Quartz
import UniformTypeIdentifiers

/// Combine has a Fail of its own.
private typealias Fail = GmailKit.Fail

// The desk: the Gmail connection, the inbox in memory, the thread open on
// screen, the reply being written, and what Z can undo. Every action changes the
// screen at once and tells Gmail after. A failed call puts things back.

enum Act { case archive, trash, star, unread, inbox }

@MainActor
final class Desk: ObservableObject {
    enum Phase { case starting, needClient, needSignIn, signingIn, ready }
    enum Mode { case list, read, reply }

    /// Opens the keys sheet, which the app delegate owns.
    var onKeys: (() -> Void)?
    /// A cover over the views at launch and after ten minutes away, so opening Emailer shows no mail.
    /// Emailer Mini's dot and esc lift it. Search and new mail work under it.
    @Published private(set) var covered: Bool
    private var awaySince: Date?
    var showsCover: Bool { covered && search == nil && phase == .ready }
    @Published private(set) var phase = Phase.starting
    /// The view on screen: the inbox, or one of the quiet group.
    @Published private(set) var box = Box.inbox
    /// The last delivery for bulk, newsletter and spammy. They show mail up to this moment.
    @Published private(set) var delivered: Date
    /// The Gmail search on screen in place of the view, and its headline.
    @Published private(set) var search: String?
    @Published private(set) var searchTitle = ""
    /// The ⌘K palette's text while it's open. With `finding`, it only searches Gmail, as / opens it.
    @Published var palette: String?
    @Published var paletteSel = 0
    @Published private(set) var finding = false
    /// The thread W hands to Dodo while the palette asks when to check back.
    @Published private(set) var watching: Conversation?
    /// Sign-in mail opens its newest thread as soon as it arrives.
    private var openFound = false
    @Published private(set) var rows: [Conversation] = [] { didSet { prepare() } }
    @Published private(set) var sel = 0 { didSet { prepare() } }
    @Published private(set) var mode = Mode.list {
        didSet { if (mode == .reply) != (oldValue == .reply) { onReply?(mode == .reply) } }
    }
    /// A reply opened or closed. Called once the mode has changed, since a window resized earlier draws the old one.
    var onReply: ((Bool) -> Void)?
    @Published private(set) var reply: Draft? { didSet { autosave(reply, was: oldValue) } }
    /// New mail, written in its own window.
    @Published private(set) var compose: Draft? { didSet { autosave(compose, was: oldValue) } }
    /// Open drafts, written to disk a second after you stop typing.
    private var saves: [String: AnyCancellable] = [:]
    private let store: DraftStore
    /// True for a client a test handed in, so a test can never sign the real account out.
    private let injected: Bool
    /// Drafts that wait for the open one to be sent or dropped: refused by Gmail, or found on disk at launch.
    private var held: [Draft] = []
    /// The reply to put back once its thread has been read.
    private var resume: Draft?
    /// Mails on their way to Gmail, and how many Gmail refused.
    private var sending = 0
    private var refused = 0
    /// A short message at the top right, gone after a few seconds.
    @Published private(set) var notice: String?
    @Published private(set) var error: String?
    /// True after the first read of the inbox, so an empty list means an empty inbox.
    @Published private(set) var loaded = false
    /// Goes up on ";", so the open page expands every mail.
    @Published private(set) var expand = 0

    let demo = ProcessInfo.processInfo.environment["EMAILER_DEMO"] != nil
    let book: Book
    private(set) var email = ""
    /// The account and its send-as addresses, lowercased: "me" in the list, "you" in a thread, never in reply all.
    @Published private(set) var mine: Set<String> = []
    /// Each of those addresses with the name it sends under.
    private var aliases: [String: String] = [:]
    /// The thread whose remote images are showing, after I, keyed by the thread and its mails.
    /// New mail in that thread turns them off again.
    @Published private(set) var images: String?
    /// The thread H shows the other way round: text where Emailer picked HTML, or HTML where it picked text.
    @Published private(set) var flipped: String?
    /// The mail in the open thread that N and P landed on, and that R, A and F answer. Nil means the newest.
    @Published private(set) var picked: (thread: String, letter: String)?
    /// The mail R, A and F answer.
    private var target: Letter? {
        guard let c = current else { return nil }
        return c.letters.first { $0.id == picked?.letter && c.id == picked?.thread } ?? c.letters.last
    }
    /// What the open page marks, for this thread only.
    var pickedHere: String? { picked?.thread == current?.id ? picked?.letter : nil }
    private var gmail: Gmail?
    /// Z's history, one per view, so switching views keeps it. Searches share one, which a new search empties.
    private struct Change {
        let id = UUID()
        let act: Act
        let label: String
        let items: [(c: Conversation, at: Int)]
    }
    private var undos: [String: [Change]] = [:]
    private var pending: [String: (number: Int, task: Task<Void, Never>)] = [:]

    private func remember(_ change: Change, in view: String) {
        var stack = undos[view] ?? []
        stack.append(change)
        while stack.count > 50 || stack.count > 1 && stack.reduce(0, { $0 + $1.items.count }) > 100 {
            stack.removeFirst()
        }
        undos[view] = stack
    }

    private var here: String { search == nil ? box.rawValue : "search" }
    /// The other views' rows, kept while you're elsewhere, and every thread read so far, so an unchanged one is never read twice.
    private var lists: [Box: [Conversation]] = [:]
    /// Each view's threads as Gmail last listed them, mail held for the next delivery included, so pruning keeps it.
    private var listIDs: [Box: [String]] = [:]
    private var seen: [String: Conversation] = [:]
    private var listed: Set<Box> = []
    /// The views read since Emailer came forward and since the last delivery. Tab trusts only these to be empty.
    private var checked: Set<Box> = []
    private var labelIDs: [String: String] = [:]
    /// The label the view stands for. A view that hasn't loaded yet has no rows to act on.
    private var boxLabel: String { search != nil ? "INBOX" : box.system ?? labelIDs[box.rawValue] ?? "" }
    /// Where E archives: the inbox, and search, whose results can sit anywhere.
    var archives: Bool { search != nil || box == .inbox }
    /// Calls to Gmail not yet answered, and a count of every one started. A refresh that
    /// overlaps a write is dropped, so it can't put back what you just archived.
    private var writing = 0
    private var writes = 0
    private var refreshing = false
    private var again = false
    private var sweeping = false
    /// The way Tab was going when it met a view that hadn't been read yet. It goes on once that view is.
    private var tabbing: Int?
    /// The list X asks you to confirm leaving, and until when.
    private var leaving: (letter: String, until: Date)?
    private var timer: Timer?

    var current: Conversation? { rows.indices.contains(sel) ? rows[sel] : nil }

    /// The selected thread and its neighbours get their pages ready, so Enter, E, J and K find them built.
    private func prepare() {
        let lo = min(max(sel - 1, 0), rows.count)
        Page.prepare(Array(rows[lo..<min(max(sel + 2, lo), rows.count)]))
    }
    var people: [Person] { book.people }

    init(gmail test: Gmail? = nil, drafts: URL = Paths.dir.appending(path: "drafts")) {
        store = DraftStore(dir: drafts)
        injected = test != nil
        gmail = test
        delivered = UserDefaults.standard.object(forKey: "delivered") as? Date ?? Date()
        covered = !demo || ProcessInfo.processInfo.environment["EMAILER_DEMO"] == "cover"
        // Files opened in Quick Look live only until the next launch.
        try? FileManager.default.removeItem(at: Self.cache)
        book = Book(demo: demo || injected)
        connect()
        book.load(ask: false)
        restoreDrafts()
        // The view is read every minute only while Emailer is in front. In the background the timer stops,
        // so Emailer neither wakes nor asks Gmail anything.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                cameBack()
                refresh()
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
                    MainActor.assumeIsolated { [weak self] in self?.refresh() }
                }
                timer?.tolerance = 10
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in
                self?.awaySince = Date()
                self?.timer?.invalidate()
                self?.timer = nil
            }
        }
    }

    private func connect() {
        if injected {
            phase = .ready
            refresh()
        } else if demo {
            email = "me@example.org"
            mine = [email]
            phase = .ready
            // =loading stays on the first read.
            if ProcessInfo.processInfo.environment["EMAILER_DEMO"] == "loading" { return }
            rows = Self.demoRows(Date())
            lists[.bulk] = [rows[4]]
            lists[.newsletter] = [rows[2]]
            listed = Set(Box.allCases)
            checked = listed
            // =zero empties the inbox, =rest the inbox and bulk.
            let env = ProcessInfo.processInfo.environment["EMAILER_DEMO"]
            if env == "rest" { lists[.bulk] = [] }
            if env == "zero" || env == "rest" { rows = [] }
            loaded = true
        } else if let client = OAuthClient.load(Paths.client) {
            gmail = Gmail.stored(client, .app)
            phase = gmail == nil ? .needSignIn : .ready
            refresh()
        } else {
            phase = .needClient
        }
    }

    func signIn() {
        guard !demo, let client = OAuthClient.load(Paths.client) else { return phase = .needClient }
        phase = .signingIn
        Task {
            do {
                gmail = try await Gmail.signIn(client, .app, app: "Emailer", scope: Gmail.modify)
                phase = .ready
                error = nil
                refresh()
                restoreDrafts()
            } catch {
                phase = .needSignIn
                self.error = Self.describe(error)
            }
        }
    }

    // MARK: Views

    /// g i, g s, g b, g n, g p and g r, or the headline's menu. Z's history stays with the view it was made in.
    func go(_ b: Box) {
        guard !holdForReply(), b != box || search != nil else { return }
        if search == nil { lists[box] = rows }
        search = nil
        shelveResume()
        tabbing = nil
        box = b
        rows = lists[b] ?? []
        sel = 0
        mode = .list
        loaded = listed.contains(b)
        refresh()
    }

    /// Tab and ⇧Tab in the list step through the round and skip empty views, so the round ends at the inbox.
    /// At a view that hasn't been read since Emailer came forward, Tab waits for the read. With `sure` it
    /// goes in without one, for when Gmail doesn't answer.
    func cycle(_ step: Int, sure: Bool = false) {
        tabbing = nil
        let r = Box.round, n = r.count
        var i = r.firstIndex(of: box) ?? 0
        repeat {
            i = (i + step + n) % n
            if r[i] != .inbox, !checked.contains(r[i]) {
                if sure { break }
                tabbing = step
                return sweep()
            }
        } while r[i] != .inbox && lists[r[i], default: []].isEmpty
        r[i] == .inbox ? showInbox() : go(r[i])
    }

    /// Any other key calls off a Tab that is still waiting.
    func cancelTab() { tabbing = nil }

    private func tabOn(sure: Bool = false) {
        guard let step = tabbing else { return }
        if mode == .list, palette == nil, search == nil { cycle(step, sure: sure) } else { tabbing = nil }
    }

    // MARK: Search

    /// Shows what a Gmail search finds in place of the view. Esc or U goes back to the view.
    func find(_ q: String, title: String? = nil, open: Bool = false) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !holdForReply() else { return }
        if search == nil { lists[box] = rows }
        search = q
        searchTitle = title ?? q
        rows = []
        sel = 0
        mode = .list
        undos["search"] = nil
        openFound = open
        shelveResume()
        if demo {
            let words = q.lowercased().split(separator: " ")
            show(Self.demoRows(Date()).filter { c in words.allSatisfy { w in "\(c.subject) \(c.letters.map(\.from))".lowercased().contains(w) } })
            loaded = true
            if open, !rows.isEmpty { self.open() }
            return
        }
        loaded = false
        refresh()
    }

    func endSearch() {
        guard search != nil, mode == .list else { return }
        search = nil
        shelveResume()
        rows = lists[box] ?? []
        sel = 0
        loaded = listed.contains(box)
        refresh()
    }

    /// ⌘L finds sign-in mail from the last half hour, wherever a filter put it, and opens the newest.
    func signInMail() {
        let since = Int(Date().timeIntervalSince1970) - 1800
        find("after:\(since) -in:sent {subject:code subject:verification subject:verify subject:\"sign in\" subject:\"sign-in\" subject:signin subject:\"log in\" subject:login subject:passcode subject:\"one-time\" subject:otp subject:\"magic link\"}",
             title: "Sign-in mail", open: true)
    }

    /// Marks a search for one thread by its id. No Gmail search looks like it.
    private static let one = "emailer-thread:"
    private var single: Bool { search?.hasPrefix(Self.one) == true }

    /// Opens one thread wherever it sits, from emailer://thread/<id> or to put a reply back. Esc returns to the view.
    func openThread(_ id: String) {
        guard phase == .ready, !id.isEmpty, id.allSatisfy(\.isHexDigit) else { return }
        find(Self.one + id, title: "Thread", open: true)
    }

    /// ⌘G opens Gmail in the browser, at the open thread if there is one, signed in as Emailer's account.
    /// Under the cover it opens the inbox, since the thread behind it isn't showing.
    func openGmail() {
        if let u = URL(string: gmailURL(mode == .read && !showsCover ? current?.id : nil)) { NSWorkspace.shared.open(u) }
    }

    /// Gmail in the browser as Emailer's account, at a thread or else the inbox.
    func gmailURL(_ thread: String?) -> String {
        var url = "https://mail.google.com/mail/"
        if !email.isEmpty, let a = email.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) { url += "?authuser=\(a)" }
        return url + (thread.map { "#all/\($0)" } ?? "#inbox")
    }

    // MARK: Palette

    struct Command: Identifiable {
        let title: String
        let key: String
        let run: @MainActor () -> Void
        var id: String { title }
    }

    func openPalette(find: Bool = false) {
        guard phase == .ready, mode != .reply else { return }
        // The cover shows no mail, so its palette only searches.
        finding = find || showsCover
        watching = nil
        paletteSel = 0
        palette = ""
    }

    func closePalette() { palette = nil }

    /// The commands that fit what's on screen, filtered by what's typed. Typed text can always go to Gmail as a search.
    var paletteItems: [Command] {
        let text = (palette ?? "").trimmingCharacters(in: .whitespaces)
        let searchRow = Command(title: "Search Gmail for “\(text)”", key: "↵") { [weak self] in self?.find(text) }
        if finding { return text.isEmpty ? [] : [searchRow] }
        if let w = watching {
            return [Command(title: "Watch in Dodo, check back \(text.isEmpty ? "in a week" : text)", key: "↵") { [weak self] in self?.watch(w, text) }]
        }
        let hits = commands.filter { Self.matches($0.title, text) }
        return text.isEmpty ? hits : hits + [searchRow]
    }

    /// Each typed word starts a word of the title, so "r" finds Reply, not Forward.
    nonisolated static func matches(_ title: String, _ typed: String) -> Bool {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        return typed.lowercased().split(separator: " ").allSatisfy { w in words.contains { $0.hasPrefix(w) } }
    }

    func runPalette(_ i: Int? = nil) {
        let items = paletteItems
        let i = i ?? paletteSel
        guard items.indices.contains(i) else { return }
        palette = nil
        items[i].run()
    }

    private var commands: [Command] {
        var c: [Command] = []
        func add(_ title: String, _ key: String, _ run: @escaping @MainActor (Desk) -> Void) {
            c.append(Command(title: title, key: key) { [weak self] in if let self { run(self) } })
        }
        if let t = current, mode == .read || !rows.isEmpty {
            add("Reply", "R") { $0.open(); $0.startReply(all: false) }
            add("Reply all", "A") { $0.open(); $0.startReply(all: true) }
            add("Forward", "F") { $0.open(); $0.startForward() }
            add(archives ? "Archive" : box == .starred ? "Unstar" : "Remove from \(box.title)", "E") { $0.act(.archive) }
            add("Trash", "#") { $0.act(.trash) }
            add(t.starred ? "Unstar" : "Star", "S") { $0.act(.star) }
            add("Mark unread", "⇧U") { $0.act(.unread) }
            if box != .inbox || search != nil { add("Move to the inbox", "M") { $0.act(.inbox) } }
            if canWatch { add("Watch in Dodo", "W") { $0.startWatch() } }
            if t.letters.contains(where: \.bulk) { add("Unsubscribe", "X") { $0.unsubscribe() } }
        }
        if mode == .read, let t = current {
            if t.letters.contains(where: { $0.html != nil }) { add(showsImages(t) ? "Hide images" : "Load images", "I") { $0.toggleImages() } }
            if !files.isEmpty { add("Quick Look the files", "Space") { $0.peek() } }
            if target?.attachments.isEmpty == false { add("Save this mail's files to Downloads", "⌘S") { $0.saveFiles() } }
            if t.letters.contains(where: { $0.html != nil && $0.text != nil }) {
                add(flipped == t.id ? "Show as Emailer chose" : "Show the other version, text or HTML", "H") { $0.toggleView() }
            }
            if t.letters.count > 1 {
                add("Next mail down the thread", "N") { $0.pick(1) }
                add("Previous mail up the thread", "P") { $0.pick(-1) }
            }
            add("Expand every mail", ";") { $0.expandAll() }
        }
        add("Compose", "C") { $0.newMail() }
        add("Search Gmail", "/") { $0.openPalette(find: true) }
        add("Sign-in mail", "⌘L") { $0.signInMail() }
        add(mode == .read ? "Open this thread in Gmail" : "Open Gmail", "⌘G") { $0.openGmail() }
        for b in Box.allCases where b != box || search != nil { add("Go to \(b.title)", b == .inbox ? "B" : "G \(b.key.uppercased())") { $0.go(b) } }
        add("Deliver now", "⌘R") { $0.deliverNow() }
        if mode == .list, !archives, !rows.isEmpty { add("Trash all in \(box.title)", "⌘⌫") { $0.trashAll() } }
        add("Undo", "Z") { $0.undo() }
        add("Keys", "?") { $0.onKeys?() }
        return c
    }

    // MARK: Watch

    /// Opens the palette as a prompt for the check-back date.
    func startWatch() {
        guard phase == .ready, mode != .reply, let c = current else { return }
        guard canWatch else { return flash("Dodo isn't installed") }
        watching = c
        finding = false
        paletteSel = 0
        palette = ""
    }

    /// Adds the todo, then takes the thread out of the view. A date Dodo can't read adds nothing and moves nothing.
    func watch(_ c: Conversation, _ when: String) {
        let when = when.isEmpty ? "in 1w" : when
        let them = c.letters.last { !$0.mine(mine) } ?? c.letters.first
        let from = addresses(them?.from ?? "").first.map { $0.display } ?? them?.from ?? ""
        let notes = ["From \(from)", c.subject, gmailURL(c.id)].joined(separator: "\n")
        Task {
            do {
                let out = try await Self.runDodo(["add", "Watch: \(Self.watchTitle(c.subject))", "--raw", "--tag", "work",
                                                   "--date", when, "--notes", notes, "--json", "--actor", "pascal"])
                guard let todo = try? JSONDecoder().decode(DodoTodo.self, from: out), let date = todo.date else {
                    throw DodoFail("Dodo sent no todo back")
                }
                try await Self.runDodo(["wait", todo.id, date, "--json", "--actor", "pascal"])
                // By row, so a thread you moved on to stays open.
                var done = ""
                if let i = rows.firstIndex(where: { $0.id == c.id }), mode != .reply {
                    act(.archive, at: i)
                    done = notice ?? ""
                }
                flash("In Dodo until \(Self.day(date)). " + done)
            } catch {
                flash("Not added to Dodo. \(error.localizedDescription)")
            }
        }
    }

    /// Ten minutes in the background bring the cover back, unless a reply is open.
    private func cameBack() {
        if let a = awaySince, Date().timeIntervalSince(a) > 600, mode != .reply { covered = true }
        awaySince = nil
        // Mail may have come or gone elsewhere, so Tab waits for a new read of each view.
        if !demo { checked = [] }
    }

    func uncover() {
        covered = false
        awaySince = nil
    }

    /// The inbox list, from wherever you were, except mid-reply.
    func showInbox() {
        uncover()
        guard !holdForReply() else { return }
        if box != .inbox || search != nil { return go(.inbox) }
        mode = .list
        refresh()
    }

    /// ⌘R delivers bulk, newsletter and spammy now, as a scheduled delivery would.
    func deliverNow() {
        guard !holdForReply() else { return }
        setDelivered(Date())
        flash("Delivered")
        refresh()
    }

    /// Mid-reply the view stays where it is. True, with a word why, when a reply holds it.
    private func holdForReply() -> Bool {
        guard mode == .reply else { return false }
        flash("Finish or discard the reply first")
        return true
    }

    private func setDelivered(_ d: Date) {
        delivered = d
        guard !demo else { return }
        // The delivery may have filled the gated views.
        checked.subtract(Box.allCases.filter(\.gated))
        UserDefaults.standard.set(d, forKey: "delivered")
    }

    // MARK: Reading the view

    /// Lists the view and reads only the threads that changed since last time. A gated view shows mail
    /// up to the last delivery.
    func refresh() {
        let due = Delivery.cutoff(delivered, now: Date())
        if due != delivered { setDelivered(due) }
        guard phase == .ready, let gmail else { return }
        // A view switched to mid-read gets its own read once this one ends.
        guard !refreshing else { return again = true }
        refreshing = true
        let started = writes, b = box, q = search
        Task {
            defer {
                refreshing = false
                if again { again = false; refresh() }
            }
            do {
                email = try await gmail.me()
                if aliases.isEmpty {
                    aliases = (try? await gmail.addresses()) ?? [email.lowercased(): ""]
                    mine = Set(aliases.keys)
                }
                let list: [(id: String, history: String)]
                if let q, q.hasPrefix(Self.one) {
                    list = try await gmail.one(String(q.dropFirst(Self.one.count)))
                } else if let q {
                    list = try await gmail.list(q: q)
                } else {
                    if b.system == nil, labelIDs[b.rawValue] == nil { labelIDs = try await gmail.labels() }
                    guard let label = b.system ?? labelIDs[b.rawValue] else { throw Fail.other("Gmail has no label named \(b.rawValue)") }
                    list = try await gmail.list(label)
                }
                for c in rows { seen[c.id] = c }
                let fresh = try await gmail.threads(list.filter { seen[$0.id]?.history != $0.history }.map(\.id))
                for c in fresh { seen[c.id] = c }
                guard writing == 0, started == writes else { return retry() }
                var next = list.compactMap { seen[$0.id] }
                if q == nil { listIDs[b] = list.map(\.id) }
                prune(keeping: list.map(\.id))
                guard q == search else { return }
                if q == nil {
                    if b.gated { next = next.filter { $0.at <= delivered } }
                    listed.insert(b)
                    checked.insert(b)
                    guard b == box else { return lists[b] = next }
                }
                // The open thread stays while you're in it, even when it left the view elsewhere.
                if mode != .list, let open = current, !next.contains(where: { $0.id == open.id }) {
                    next.insert(open, at: min(sel, next.count))
                }
                show(next)
                loaded = true
                error = nil
                sweep()
                if openFound, q != nil {
                    openFound = false
                    sel = 0
                    open()
                    putBack()
                }
            } catch Fail.auth {
                signOut()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    /// Reads the other views in the background after each read of the one on screen, so a switch shows its rows
    /// at once and Tab knows which views are empty. A gated view can't change until its next delivery, so one
    /// read lasts until then.
    private func sweep() {
        guard let gmail, !sweeping else { return }
        sweeping = true
        Task {
            var overlapped = false
            defer {
                sweeping = false
                // A Tab still waiting asks again when a write got in the way. Otherwise Gmail didn't answer,
                // so Tab goes in and the view says why.
                if tabbing != nil, overlapped { sweepSoon() } else { tabOn(sure: true) }
            }
            if labelIDs.isEmpty { labelIDs = (try? await gmail.labels()) ?? [:] }
            for b in Box.round + [.starred] where !b.gated || !checked.contains(b) {
                let started = writes
                // A label Gmail doesn't have holds nothing, so Tab passes it.
                if b.system == nil, !labelIDs.isEmpty, labelIDs[b.rawValue] == nil { checked.insert(b) }
                guard b != box, let label = b.system ?? labelIDs[b.rawValue],
                      let list = try? await gmail.list(label),
                      let fresh = try? await gmail.threads(list.filter { seen[$0.id]?.history != $0.history }.map(\.id))
                else { continue }
                for c in fresh { seen[c.id] = c }
                // A switch to the view, or an archive or trash meanwhile, wins over this read.
                // A refresh meanwhile may have pruned a thread this list counted on, so the next sweep takes it.
                guard b != box, writing == 0, started == writes, list.allSatisfy({ seen[$0.id] != nil }) else {
                    overlapped = true
                    continue
                }
                var next = list.compactMap { seen[$0.id] }
                if b.gated { next = next.filter { $0.at <= delivered } }
                lists[b] = next
                listIDs[b] = list.map(\.id)
                listed.insert(b)
                checked.insert(b)
                tabOn()
            }
        }
    }

    private func sweepSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            sweep()
        }
    }

    /// Forgets threads no view holds any more, so a day of searches and archiving doesn't pile up bodies in memory.
    private func prune(keeping ids: [String]) {
        var keep = Set(ids).union(listIDs.values.joined())
        for c in rows { keep.insert(c.id) }
        for l in lists.values { for c in l { keep.insert(c.id) } }
        seen = seen.filter { keep.contains($0.key) }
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
        guard mode == .read else { return }
        mode = .list
        // A list of one thread says nothing, so it goes straight back to the view.
        if single { endSearch() }
    }

    /// I shows the open thread's remote images, or hides them again. They stay off for every other thread.
    func toggleImages() {
        guard mode != .list, let c = current else { return }
        images = showsImages(c) ? nil : Self.imageKey(c)
    }

    func showsImages(_ c: Conversation) -> Bool { images == Self.imageKey(c) }

    private static func imageKey(_ c: Conversation) -> String { ([c.id] + c.letters.map(\.id)).joined(separator: "/") }

    /// H, for mail Emailer shows the wrong way. Every other thread keeps Emailer's choice.
    func toggleView() {
        guard mode != .list, let c = current else { return }
        flipped = flipped == c.id ? nil : c.id
    }

    /// N moves down the page to the next older mail, P back up toward the newest.
    func pick(_ step: Int) {
        guard mode == .read, let c = current, c.letters.count > 1, let t = target,
              let i = c.letters.firstIndex(where: { $0.id == t.id }) else { return }
        let j = min(max(i - step, 0), c.letters.count - 1)
        picked = (c.id, c.letters[j].id)
    }

    func expandAll() {
        if mode == .read { expand += 1 }
    }

    private func markRead() {
        guard let c = current, c.unread else { return }
        rows[sel].label("UNREAD", false)
        write("Not marked read", threads: [c.id]) { try await $0.modify(c.id, remove: ["UNREAD"]) }
    }

    // MARK: Acting

    /// E, #, S, ⇧U and M. E takes the thread out of the view you're in: archive in the inbox, unstar in
    /// Starred, the label elsewhere. M moves it to the inbox. E and M open the next thread and mark it
    /// read. # goes back to the list. `at` acts on another row and leaves the selection where it is.
    func act(_ a: Act, at index: Int? = nil) {
        let i = index ?? sel
        guard rows.indices.contains(i), mode != .reply, a != .inbox || box != .inbox || search != nil else { return }
        let c = rows[i], label = boxLabel
        let change = Change(act: a, label: label, items: [(c, i)])
        remember(change, in: here)
        switch a {
        case .archive, .trash,
             .inbox where box != .starred && search == nil:
            rows.remove(at: i)
            if i != sel {
                if i < sel { sel -= 1 }
            } else {
                sel = min(i, max(rows.count - 1, 0))
                if rows.isEmpty || a == .trash { mode = .list } else if mode == .read { markRead() }
            }
            flash(a == .archive ? (archives ? "Archived" : box == .starred ? "Unstarred" : "Removed from \(box.title)") + ". Z undoes it."
                  : a == .trash ? "Trashed. Z undoes it." : "Moved to the inbox. Z undoes it.")
        case .inbox:
            rows[i].label("INBOX", true)
            flash("Also in the inbox now. Z undoes it.")
        case .star:
            rows[i].label("STARRED", !c.starred)
        case .unread:
            rows[i].label("UNREAD", true)
            mode = .list
        }
        let failed = switch a {
        case .archive: "Not done"
        case .trash: "Not trashed"
        case .star: "Star not changed"
        case .unread: "Not marked unread"
        case .inbox: "Not moved"
        }
        let own = search == nil && box.system == nil
        write(failed, threads: [c.id], rollback: change) { g in
            switch a {
            case .archive: try await g.modify(c.id, remove: [label, "UNREAD"])
            case .trash:
                try await g.modify(c.id, remove: ["UNREAD"])
                try await g.trash(c.id)
            case .star: try await g.modify(c.id, add: c.starred ? [] : ["STARRED"], remove: c.starred ? ["STARRED"] : [])
            case .unread: try await g.modify(c.id, add: ["UNREAD"])
            case .inbox: try await g.modify(c.id, add: ["INBOX"], remove: own ? [label] : [])
            }
        }
        // A thread opened on its own leaves nothing behind it. Z in the view still takes this back.
        if single, rows.isEmpty {
            if a == .trash || archives && box == .inbox { lists[box]?.removeAll { $0.id == c.id } }
            if let u = undos["search"]?.popLast() { remember(u, in: box.rawValue) }
            endSearch()
        }
    }

    func unsubscribe() {
        guard mode != .reply, let c = current else { return }
        guard let l = target?.bulk == true ? target : c.letters.last(where: \.bulk),
              let way = Unsubscribe(header: l.unsubscribe) else { return flash("This mail has no unsubscribe link") }
        let destination = switch way {
        case .mail(let m): "review mail to \(m.to)"
        case .web(let u): "open \(u.host ?? u.absoluteString)"
        }
        guard let w = leaving, w.letter == l.id, Date() < w.until else {
            leaving = (l.id, Date().addingTimeInterval(3))
            return flash("Press X again to \(destination)")
        }
        leaving = nil
        if demo { return flash(destination) }
        switch way {
        case .web(let u):
            NSWorkspace.shared.open(u)
            flash("Finish in the browser")
        case .mail(let m):
            guard compose == nil else { return flash("Finish your open draft first") }
            write(to: m)
            compose?.from = replyFrom(l, aliases: aliases, account: email)
            compose?.signOff = []
            compose?.footer = []
        }
    }

    /// ⌘⌫ in a label view trashes everything it shows. Mail held for the next delivery stays.
    func trashAll() {
        guard !archives, mode == .list, !rows.isEmpty else { return }
        let items = rows.enumerated().map { ($0.element, $0.offset) }
        remember(Change(act: .trash, label: boxLabel, items: items), in: here)
        rows = []
        sel = 0
        flash("Trashed all \(items.count). Z undoes it.")
        write("Not all trashed", threads: items.map { $0.0.id }) { g in
            for (c, _) in items {
                try await g.modify(c.id, remove: ["UNREAD"])
                try await g.trash(c.id)
            }
        }
    }

    /// Z puts back the last action in this view, up to the history limit.
    func undo() {
        guard mode != .reply else { return }
        guard let u = undos[here]?.popLast() else { return flash("Nothing to undo") }
        let (a, label, items) = (u.act, u.label, u.items)
        for (c, i) in items { put(c, at: i) }
        if let first = items.first { sel = rows.firstIndex { $0.id == first.c.id } ?? sel }
        flash("Undone")
        let own = search == nil && box.system == nil
        write("Not undone", threads: items.map { $0.c.id }) { g in
            for (c, _) in items {
                // A search result may never have been in the inbox, so only what it had goes back.
                let had = c.letters.contains { $0.labels.contains(label) }
                let back = (had ? [label] : []) + (c.unread ? ["UNREAD"] : [])
                switch a {
                case .archive: if !back.isEmpty { try await g.modify(c.id, add: back) }
                case .trash:
                    try await g.trash(c.id, undo: true)
                    if !back.isEmpty { try await g.modify(c.id, add: back) }
                case .star: try await g.modify(c.id, add: c.starred ? ["STARRED"] : [], remove: c.starred ? [] : ["STARRED"])
                case .unread: if !c.unread { try await g.modify(c.id, remove: ["UNREAD"]) }
                case .inbox:
                    let hadInbox = c.letters.contains { $0.labels.contains("INBOX") }
                    let restore = own && had ? [label] : []
                    if !hadInbox || !restore.isEmpty {
                        try await g.modify(c.id, add: restore, remove: hadInbox ? [] : ["INBOX"])
                    }
                }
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

    // Each thread waits for its previous write, including both steps of Trash.

    private func write(_ failed: String, threads: [String], rollback: Change? = nil,
                       _ call: @escaping @Sendable (Gmail) async throws -> Void) {
        writes += 1
        guard let gmail else { return }
        let number = writes, origin = box, query = search
        let previous = threads.compactMap { pending[$0]?.task }
        writing += 1
        let task = Task {
            defer {
                writing -= 1
                for id in threads where pending[id]?.number == number { pending[id] = nil }
            }
            for prior in previous { await prior.value }
            guard self.gmail === gmail else { return }
            do {
                try await call(gmail)
            } catch Fail.auth {
                signOut()
            } catch {
                if let rollback {
                    for key in Array(undos.keys) { undos[key]?.removeAll { $0.id == rollback.id } }
                    if origin == box && query == search {
                        for (c, i) in rollback.items { put(c, at: i) }
                    } else if query == nil {
                        lists[origin] = nil
                        listed.remove(origin)
                        checked.remove(origin)
                    }
                }
                flash("\(failed). \(firstLine(Self.describe(error)))")
                retry()
            }
        }
        for id in threads { pending[id] = (number, task) }
    }

    // MARK: Replying

    /// R answers the newest mail's sender, A everyone on it. The newest mail is the one quoted.
    func startReply(all: Bool) {
        guard let c = current, let l = target, mode != .reply else { return }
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
        d.footer = Self.footer(from: d.from, wroteBefore: c.letters.contains { $0.labels.contains("SENT") })
        reply = d
        mode = .reply
        markRead()
    }

    /// F forwards the newest mail, or the one N and P picked, with its files. To starts empty.
    func startForward() {
        guard let c = current, let l = target, mode != .reply else { return }
        guard !email.isEmpty else { return flash("Still connecting to Gmail") }
        book.load(ask: true)
        let d = Draft()
        d.subject = l.subject.lowercased().hasPrefix("fwd:") ? l.subject : "Fwd: \(l.subject)"
        d.parent = .init(id: l.id, thread: c.id, messageID: l.messageID, references: l.references)
        d.quote = Quote(l, forward: true)
        d.files = l.attachments
        d.from = replyFrom(l, aliases: aliases, account: email)
        d.signOff = Self.signOff()
        // A forward goes to new people, so it always carries the footer.
        d.footer = Self.footer(from: d.from, wroteBefore: false)
        reply = d
        mode = .reply
        markRead()
    }

    /// C starts a new mail in its own window. One at a time: C again brings it back.
    func newMail() {
        guard phase == .ready, compose == nil else { return }
        book.load(ask: true)
        let d = Draft()
        d.signOff = Self.signOff()
        d.footer = Self.footer(from: nil, wroteBefore: false)
        compose = d
    }

    /// A mailto: link, from a mail or any other app, opens as a new mail. One you're writing stays as it is.
    func write(to link: Mailto) {
        guard phase == .ready else { return }
        if let d = compose, !d.blank { return d.error = "Send or discard this mail first, then click the address again" }
        compose = nil
        newMail()
        compose?.to = link.to
        compose?.cc = link.cc
        compose?.bcc = link.bcc
        compose?.subject = link.subject
        compose?.body = link.body
    }

    /// Esc: the first press on a draft with text arms, the second discards.
    func discard(_ d: Draft) {
        guard d.mayDiscard() else { return }
        if d === compose {
            compose = nil
        } else {
            reply = nil
            mode = current == nil ? .list : .read
        }
        if !demo { store.remove(d) }
        bringHeld()
    }

    // MARK: Keeping drafts

    private func autosave(_ d: Draft?, was old: Draft?) {
        if let old { saves[old.id] = nil }
        guard !demo, let d else { return }
        saves[d.id] = d.objectWillChange.debounce(for: .seconds(1), scheduler: RunLoop.main).sink { [weak self, weak d] _ in
            if let d { self?.keep(d) }
        }
    }

    private func keep(_ d: Draft, sending: Bool = false) {
        guard !demo else { return }
        guard !d.blank || sending else { return store.remove(d) }
        do { try store.save(d, sending: sending) } catch { flash("Draft not saved. \(firstLine(error.localizedDescription))") }
    }

    private func restoreDrafts() {
        guard !demo, phase == .ready else { return }
        // Signing in again finds the drafts already open on disk too.
        let open = Set(([reply, compose, resume].compactMap { $0 } + held).map(\.id))
        store.load().filter { !open.contains($0.id) }.forEach(bring)
    }

    /// Puts a draft back on screen: a new mail in its window, a reply with its thread. With one open already, it waits.
    private func bring(_ d: Draft) {
        guard let p = d.parent else {
            if compose == nil { compose = d } else { held.append(d) }
            return
        }
        guard mode != .reply, resume == nil else { return held.append(d) }
        if let i = rows.firstIndex(where: { $0.id == p.thread }) {
            uncover()
            sel = i
            reply = d
            mode = .reply
        } else {
            openThread(p.thread)
            resume = d
        }
    }

    private func bringHeld() {
        let h = held
        held = []
        h.forEach(bring)
    }

    /// The thread a reply belongs to has been read. When it's gone, the reply becomes a new mail.
    private func putBack() {
        guard let d = resume else { return }
        resume = nil
        if current != nil {
            reply = d
            mode = .reply
        } else {
            endSearch()
            d.parent = nil
            bring(d)
        }
    }

    /// You went elsewhere before the reply's thread was read, so the reply waits its turn.
    private func shelveResume() {
        guard let d = resume else { return }
        resume = nil
        held.append(d)
    }

    /// True while Gmail hasn't answered for a sent mail, an archive or a trash.
    var busy: Bool { sending > 0 || writing > 0 }

    /// Writes open drafts to disk now, for a quit.
    func keepDrafts() { [reply, compose].compactMap { $0 }.forEach { keep($0) } }

    /// Waits for Gmail before a quit: up to 30 seconds for mail, 5 for the rest. False when a mail was refused,
    /// so it can be seen. One still on its way after that is on disk and comes back at the next launch.
    func settle() async -> Bool {
        if sending > 0 { flash("Sending before Emailer quits") }
        let before = refused, start = Date()
        while Date().timeIntervalSince(start) < (sending > 0 ? 30 : 5), busy { try? await Task.sleep(for: .milliseconds(50)) }
        return refused == before
    }

    var attaching: Bool { (compose?.loadingFiles ?? 0) + (reply?.loadingFiles ?? 0) > 0 }

    func send(_ d: Draft) {
        guard d.loadingFiles == 0 else { return }
        guard gmail != nil || demo else { d.error = "Sign in before sending"; return }
        let to = addresses(d.to)
        let cc = addresses(d.cc)
        let bcc = addresses(d.bcc)
        guard !to.isEmpty else { d.error = "Add someone to send to"; return }
        if let bad = (to + cc + bcc).first(where: { $0.email.isEmpty }) { d.error = "No address for “\(bad.name)”"; return }
        let copy = d.copy()
        let fresh = d === compose
        if fresh { compose = nil } else { reply = nil; mode = current == nil ? .list : .read }
        let mime: @Sendable ([Attachment]) -> String = {
            [from = copy.from, subject = copy.subject, body = copy.body, signOff = copy.signOff,
             footer = copy.footer, quote = copy.quote, parent = copy.parent] files in
            Outgoing.mime(to: to, cc: cc, bcc: bcc, from: from, subject: subject, body: body, signOff: signOff, footer: footer,
                          quote: quote, files: files, inReplyTo: parent?.messageID ?? "", references: parent?.references ?? "")
        }
        if demo { return print(mime(copy.files)) }
        keep(copy, sending: true)
        guard let gmail else { return }
        bringHeld()
        sending += 1
        Task {
            defer { sending -= 1 }
            do {
                // A forward's files come from Gmail first.
                var files = copy.files
                for i in files.indices where files[i].data == nil { files[i].data = try await gmail.file(files[i]) }
                guard Self.remaining(files) >= 0 else { throw Fail.other("Gmail takes 25 MB in all") }
                let raw = await Task.detached(priority: .userInitiated) { [files] in mime(files) }.value
                try await gmail.send(raw, thread: copy.parent?.thread)
                store.remove(copy)
                refresh()
            } catch {
                copy.error = "Not sent. \(Self.describe(error))"
                refused += 1
                keep(copy)
                bring(copy)
                if held.contains(where: { $0 === copy }) { flash("“\(copy.subject)” wasn't sent. It opens after this one.") }
                if case Fail.auth = error { signOut() }
            }
        }
    }

    // MARK: Files

    private static func remaining(_ files: [Attachment]) -> Int {
        files.reduce(25_000_000) { $0 - ($1.data?.count ?? 0) }
    }

    // Bound the read even if the file grows after the size check.

    nonisolated static func readAttachment(_ url: URL, limit: Int) throws -> Attachment {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw Fail.other("Choose a regular file") }
        let large = Fail.other("Gmail takes 25 MB in all")
        guard let size = info.fileSize, size <= limit else { throw large }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(1_048_576, limit - data.count + 1)), !chunk.isEmpty {
            guard chunk.count <= limit - data.count else { throw large }
            data.append(chunk)
        }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return Attachment(name: url.lastPathComponent, type: type, data: data)
    }

    func attach(_ urls: [URL], to d: Draft) {
        d.loadingFiles += 1
        Task {
            defer { d.loadingFiles -= 1 }
            for url in urls {
                let limit = Self.remaining(d.files)
                do {
                    let file = try await Task.detached(priority: .userInitiated) {
                        try Self.readAttachment(url, limit: limit)
                    }.value
                    guard (file.data?.count ?? 0) <= Self.remaining(d.files) else { throw Fail.other("Gmail takes 25 MB in all") }
                    d.files.append(file)
                } catch {
                    d.error = "Couldn't attach \(url.lastPathComponent). \(firstLine(Self.describe(error)))"
                }
            }
        }
    }

    func pickFiles(for d: Draft) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        guard p.runModal() == .OK else { return }
        attach(p.urls, to: d)
    }

    /// The open thread's files, newest mail first.
    var files: [Attachment] { current.map { $0.letters.reversed().flatMap(\.attachments) } ?? [] }

    /// Space shows the thread's files in Quick Look; a click on a name in the page shows that one.
    func peek(message: String? = nil, index: Int? = nil) {
        var list = files
        if let message, let index, let a = current?.letters.first(where: { $0.id == message })?.attachments, a.indices.contains(index) {
            list = [a[index]]
        }
        guard !list.isEmpty else { return }
        fetch(list, into: nil) { Peek.shared.show($0) }
    }

    private static let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]

    /// ⌘S saves the files of the mail N and P picked, the newest by default, to Downloads and shows them in the Finder.
    func saveFiles() {
        guard mode == .read, let a = target?.attachments else { return }
        guard !a.isEmpty else { return flash("This mail has no files. N and P pick another.") }
        fetch(a, into: Self.downloads) { NSWorkspace.shared.activateFileViewerSelecting($0) }
    }

    /// ⌘S in Quick Look saves only the file showing, and Quick Look stays open for the next.
    func save(shown url: URL) {
        let to = freeName(in: Self.downloads, url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: to)
            flash("Saved \(to.lastPathComponent) to Downloads")
        } catch {
            flash("Not saved. \(firstLine(error.localizedDescription))")
        }
    }

    private static let cache = FileManager.default.temporaryDirectory.appending(path: "emailer-files")

    /// Writes the files to `dir` under names not yet taken there, or to the cache, one folder per message.
    private func fetch(_ list: [Attachment], into dir: URL?, then: @escaping @MainActor ([URL]) -> Void) {
        let gmail = gmail
        Task {
            do {
                var urls: [URL] = []
                for a in list {
                    var data = a.data
                    if data == nil { data = try await gmail?.file(a) }
                    guard let data else { continue }
                    let folder = dir ?? Self.cache.appending(path: safeName(a.message))
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = dir == nil ? folder.appending(path: safeName(a.name)) : freeName(in: folder, safeName(a.name))
                    try data.write(to: url)
                    urls.append(url)
                }
                then(urls)
            } catch {
                flash("Couldn't fetch the files. \(firstLine(Self.describe(error)))")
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

    /// The footer goes on my first mail in a thread, and only from the account's own address.
    /// Mail from another address of mine, such as pascal@finette.com, never carries it.
    private static func footer(from: Address?, wroteBefore: Bool) -> [String] {
        guard from == nil, !wroteBefore else { return [] }
        return Outgoing.signOff((try? String(contentsOf: Paths.footer, encoding: .utf8)) ?? "")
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
        if !injected { Keychain.app.delete() }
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

    /// EMAILER_DEMO=1 shows these and talks to no one.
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
        last.attachments = [Attachment(name: "agenda-march.txt", type: "text/plain", message: "d1c",
                                       data: Data("Thursday 19 March\n9:30 Welcome\n10:00 OUTLEARN masterclass\n13:00 Lunch".utf8))]
        var stats = letter("d2", "Substack <no-reply@substack.com>", "Your weekly stats for radical Briefing", 300,
                           html: "<html><head><style>body{font-family:Georgia,serif}</style></head><body><div style=\"max-width:560px;margin:auto\"><h2>Your week on radical Briefing</h2><p>You gained <b>214</b> subscribers.</p><p><a href=\"https://substack.com\">See your dashboard</a></p><img src=\"https://example.com/pixel.gif\" width=1 height=1></div></body></html>")
        stats.labels.insert("STARRED")
        stats.bulk = true
        stats.unsubscribe = "<https://example.com/unsubscribe>"
        return [
            Conversation(id: "t1", history: "1", letters: [first, mine, last]),
            Conversation(id: "t2", history: "1", letters: [letter("d3", "Marc Schröder <marc@example.com>", "Quick question about the OUTLEARN foreword", 60, unread: true, text: "Do you have ten minutes this week?")]),
            Conversation(id: "t3", history: "1", letters: [stats]),
            Conversation(id: "t4", history: "1", letters: [letter("d4", "Berkeley Haas <events@haas.berkeley.edu>", "Speaker logistics and parking", 60 * 26, text: "Parking is in lot C.")]),
            Conversation(id: "t5", history: "1", letters: [letter("d5", "United Airlines <united@news.united.com>", "Your trip to SFO is coming up", 60 * 24 * 4, text: "Check in opens tomorrow.")]),
        ]
    }

    /// For screenshots: EMAILER_DEMO=read opens the first thread, =reply replies to it, =html opens the newsletter, =images with its images,
    /// =forward forwards the first thread, =peek shows its file, =compose opens a new mail,
    /// =bulk and =empty open the quiet group, =zero shows an empty inbox, =rest an empty bulk view.
    func demoStart() {
        switch ProcessInfo.processInfo.environment["EMAILER_DEMO"] {
        case "read": open()
        case "html": select(2); open()
        case "images": select(2); open(); toggleImages()
        case "reply": open(); startReply(all: true); reply?.body = "Perfect, see you on **Thursday**.\n\n- Marc, please send me the list too."
        case "forward": open(); startForward()
        case "peek": open(); peek()
        case "pick": open(); pick(1)
        case "palette": open(); openPalette(); palette = "r"
        case "search": find("esade")
        case "bulk": go(.bulk)
        case "empty": go(.spammy)
        case "rest": go(.bulk)
        case "compose": newMail(); compose?.to = "Lena Hoffmann <lena.hoffmann@esade.edu>"; compose?.subject = "Slides for Thursday"
            compose?.body = "Hi Lena,\n\nThe slides are attached. **Two things** for *Thursday*:\n\n1. The room needs a second screen\n2. Lunch for 42\n  - vegetarian options\n\nPascal"
            compose?.files = [Attachment(name: "outlearn-esade.key", type: "application/octet-stream", data: Data(count: 1_200_000))]
        default: break
        }
    }
}

/// What an error says before its details, short enough for one line.
func firstLine(_ s: String) -> String { String(s.prefix { !$0.isNewline }) }

/// A file name from a mail, safe to write: no folders, no hidden or parent names.
func safeName(_ s: String) -> String {
    let n = s.map { "/:\\\0".contains($0) || $0.isNewline ? "-" : $0 }.reduce(into: "") { $0.append($1) }
        .trimmingCharacters(in: .whitespaces)
    return n.isEmpty || n.hasPrefix(".") ? "file" + n : n
}

/// `name` in `dir`, or "name 2.ext", "name 3.ext" and on when it is taken.
func freeName(in dir: URL, _ name: String) -> URL {
    let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
    var url = dir.appending(path: name)
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
        url = dir.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
        n += 1
    }
    return url
}

/// Quick Look on Emailer's own files.
@MainActor
final class Peek: NSObject, QLPreviewPanelDataSource {
    static let shared = Peek()
    private var urls: [URL] = []

    /// The file Quick Look shows while its panel has the keyboard.
    var shown: URL? {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let p = QLPreviewPanel.shared(), p.isKeyWindow,
              urls.indices.contains(p.currentPreviewItemIndex) else { return nil }
        return urls[p.currentPreviewItemIndex]
    }

    func show(_ urls: [URL]) {
        guard !urls.isEmpty, let p = QLPreviewPanel.shared() else { return }
        self.urls = urls
        p.dataSource = self
        p.reloadData()
        p.currentPreviewItemIndex = 0
        p.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }
}
