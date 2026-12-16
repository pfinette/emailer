import AppKit
import Foundation
import GmailKit

// The mail carrier: the schedule and the Gmail connection. Each round notes new
// unread inbox mail, and the dot shows until Emailer opens it. A 30-second timer and
// the wake notification check whether a round is due.

/// What survives a restart, in ~/.config/emailer-mini/state.json. Older files with a `rows` key still load.
struct Saved: Codable {
    /// The last round, in epoch seconds. The next one asks for mail after it.
    var last: Int64
    var every: Int
    var early_day: String
    var early: Int
    /// Ids the last round's search listed. Rounds overlap, and these keep the overlap from counting mail twice.
    var seen: [String]?
    /// Unread inbox mail delivered and not yet handed to Emailer. The dot shows while it holds any.
    var waiting: [String]?
}

/// Gmail's search can lag behind delivery by a few seconds. Each round looks this far back past
/// the last one, so mail that landed just before a round but wasn't searchable yet still counts.
private let overlap: TimeInterval = 600

/// A round's new mail joins what already waits. Mail the last round listed doesn't count twice.
func landed(waiting: [String], listed: [String], seen: Set<String>) -> [String] {
    waiting + listed.filter { !seen.contains($0) && !waiting.contains($0) }
}

/// What an error says before its details, short enough for one line.
func firstLine(_ s: String) -> String { String(s.prefix { !$0.isNewline }) }

@MainActor
final class Carrier: ObservableObject {
    enum Phase { case starting, needClient, needSignIn, signingIn, ready }

    @Published private(set) var phase = Phase.starting
    @Published private(set) var saved: Saved
    @Published private(set) var error: String?

    let demo = ProcessInfo.processInfo.environment["EMAILER_MINI_DEMO"] != nil
    private var gmail: Gmail?
    private var fetching = false
    private var checking = false
    private var timer: Timer?

    var waiting: Bool { !(saved.waiting ?? []).isEmpty }
    var next: Date { Schedule.nextSlot(after: Date(timeIntervalSince1970: TimeInterval(saved.last)), every: saved.every) }
    var earlyToday: Int { saved.early_day == Self.today() ? saved.early : 0 }

    init() {
        let file = demo ? nil : (try? Data(contentsOf: Paths.state)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        saved = file ?? Saved(last: Int64(Date().timeIntervalSince1970) - 3600, every: 60, early_day: "", early: 0)
        connect()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
        // Lets macOS batch the wakeups. A round a few seconds late is fine.
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
        tick()
    }

    private func connect() {
        if demo {
            // EMAILER_MINI_DEMO=signin shows the sign-in screen.
            phase = ProcessInfo.processInfo.environment["EMAILER_MINI_DEMO"] == "signin" ? .needSignIn : .ready
        } else if let client = OAuthClient.load(Paths.client) {
            Keychain.retired.forEach { $0.delete() }
            gmail = Gmail.stored(client, .app)
            phase = gmail == nil ? .needSignIn : .ready
        } else {
            phase = .needClient
        }
    }

    func signIn() {
        guard !demo, let client = OAuthClient.load(Paths.client) else { return phase = .needClient }
        phase = .signingIn
        Task {
            do {
                gmail = try await Gmail.signIn(client, .app, app: "Emailer Mini", scope: Gmail.readonly)
                phase = .ready
                error = nil
                tick()
            } catch {
                phase = .needSignIn
                self.error = Self.describe(error)
            }
        }
    }

    func tick() {
        guard phase == .ready else { return }
        if Schedule.due(last: Date(timeIntervalSince1970: TimeInterval(saved.last)), now: Date(), every: saved.every) {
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

    func setEvery(_ n: Int) {
        saved.every = n
        save()
        tick()
    }

    /// A click on the dot: Emailer opens on the inbox, and the dot goes. Without Emailer, Gmail opens in the browser.
    func handOff() {
        saved.waiting = []
        save()
        if !NSWorkspace.shared.open(URL(string: "emailer://inbox")!) {
            NSWorkspace.shared.open(URL(string: "https://mail.google.com/mail/")!)
        }
    }

    /// One round: unread inbox mail in [last - overlap, now), minus what the last round already listed.
    private func deliver() {
        guard !fetching else { return }
        fetching = true
        let now = Date()
        let after = Date(timeIntervalSince1970: TimeInterval(saved.last)).addingTimeInterval(-overlap)
        Task {
            defer { fetching = false }
            do {
                let listed: [String]
                if let gmail {
                    listed = try await gmail.unread(after: after, before: now)
                } else if demo {
                    // EMAILER_MINI_DEMO=empty delivers nothing, to show the quiet icon.
                    listed = ProcessInfo.processInfo.environment["EMAILER_MINI_DEMO"] == "empty" ? [] : ["demo-\(Int(now.timeIntervalSince1970))"]
                } else {
                    return
                }
                saved.waiting = landed(waiting: saved.waiting ?? [], listed: listed, seen: Set(saved.seen ?? []))
                saved.seen = listed
                saved.last = Int64(now.timeIntervalSince1970)
                save()
                error = nil
            } catch Fail.auth {
                signOut()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    /// Drops waiting mail that was read, archived or deleted elsewhere. Runs at launch, on wake and on every
    /// tick between rounds, so mail answered in Emailer or Gmail takes the dot with it. A failed check keeps it all.
    private func recheck() {
        guard let gmail, let ids = saved.waiting, !ids.isEmpty, !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                let live = try await gmail.stillUnread(ids)
                let left = (saved.waiting ?? []).filter { live.contains($0) || !ids.contains($0) }
                // Every 30 seconds while the dot shows, so write and redraw only when something left.
                guard left != saved.waiting else { return }
                saved.waiting = left
                save()
            } catch Fail.auth {
                signOut()
            } catch {}
        }
    }

    private func signOut() {
        Keychain.app.delete()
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
}
