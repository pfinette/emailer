import Foundation
import GmailKit

// Emailer's Gmail calls, on top of GmailKit: list the threads under a label or a search, read a thread
// in full, change its labels, trash and untrash it, and send.

enum Paths {
    static let dir: URL = {
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        let dir = config.appendingPathComponent("emailer")
        // Dart's folder, from before the rename, moves over once. It fails harmlessly after that.
        try? FileManager.default.moveItem(at: config.appendingPathComponent("dart"), to: dir)
        return dir
    }()
    static let client = dir.appendingPathComponent("client.json")
    /// Addresses reply all leaves out, one per line. Pascal edits it by hand.
    static let notMe = dir.appendingPathComponent("not-me.txt")
    /// The sign-off under every mail, as typed. Pascal edits it by hand.
    static let signature = dir.appendingPathComponent("signature.txt")
    /// The footer under a first mail in a thread, as markdown lines. Pascal edits it by hand.
    static let footer = dir.appendingPathComponent("footer.txt")
}

extension Keychain {
    /// Emailer's sign-in. Dart's, from before the rename, moves over once.
    static let app = Keychain(service: "local.emailer", old: "local.dart")
}

extension Gmail {
    /// The account and every address it sends as, lowercased, with the name each one sends under.
    func addresses() async throws -> [String: String] {
        struct Alias: Decodable { let sendAsEmail: String; let displayName: String? }
        struct List: Decodable { let sendAs: [Alias]? }
        let l: List = try await get("/settings/sendAs", [])
        var out = [try await me().lowercased(): ""]
        for a in l.sendAs ?? [] { out[a.sendAsEmail.lowercased()] = a.displayName ?? "" }
        return out
    }

    /// The threads under a label, or those a Gmail search finds, newest first, each with the history id that
    /// changes whenever the thread does. Search leaves out spam and trash, as Gmail does.
    func list(_ label: String? = nil, q: String? = nil) async throws -> [(id: String, history: String)] {
        struct Ref: Decodable { let id: String; let historyId: String }
        struct List: Decodable { let threads: [Ref]? }
        // shortcut: one page of 100 threads in a view and 30 in a search; page through if that ever falls short.
        var items = [URLQueryItem(name: "maxResults", value: q == nil ? "100" : "30")]
        if let label { items.append(.init(name: "labelIds", value: label)) }
        if let q { items.append(.init(name: "q", value: q)) }
        let l: List = try await get("/threads", items)
        return (l.threads ?? []).map { ($0.id, $0.historyId) }
    }

    /// One thread by id, as `list` gives it. Empty when the account doesn't have it.
    func one(_ id: String) async throws -> [(id: String, history: String)] {
        struct Ref: Decodable { let id: String; let historyId: String }
        do {
            let t: Ref = try await get("/threads/\(id)", [.init(name: "format", value: "minimal")])
            return [(t.id, t.historyId)]
        } catch Status.code(let c, _) where c == 404 || c == 400 {
            return []
        }
    }

    /// Label ids by lowercased name.
    func labels() async throws -> [String: String] {
        struct Label: Decodable { let id: String; let name: String }
        struct List: Decodable { let labels: [Label]? }
        let l: List = try await get("/labels", [])
        return Dictionary((l.labels ?? []).map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
    }

    /// Reads threads four at a time. A full read costs 10 of Gmail's 250 quota units a second per user,
    /// so four in flight stay under the limit where eight ran into it.
    func threads(_ ids: [String]) async throws -> [Conversation] {
        // One token refresh up front, so four reads at once don't each start their own.
        _ = try await token()
        var refs = ids.makeIterator()
        return try await withThrowingTaskGroup(of: Conversation?.self) { group in
            for _ in 0..<4 {
                guard let id = refs.next() else { break }
                group.addTask { try await self.thread(id) }
            }
            var out: [Conversation] = []
            while let c = try await group.next() {
                if let c { out.append(c) }
                if let id = refs.next() { group.addTask { try await self.thread(id) } }
            }
            return out
        }
    }

    /// Nil when the thread is gone or holds only drafts and trash.
    private func thread(_ id: String) async throws -> Conversation? {
        struct Thread: Decodable { let id: String; let historyId: String; let messages: [GmailMessage]? }
        do {
            let t: Thread = try await get("/threads/\(id)", [.init(name: "format", value: "full")])
            return Conversation(id: t.id, history: t.historyId, messages: t.messages ?? [])
        } catch Status.code(404, _) {
            return nil
        }
    }

    /// Send a raw RFC 5322 message. A reply names its thread so Gmail files it there.
    /// Through Gmail's upload endpoint, which takes messages up to 35 MB where the plain call stops at 5.
    func send(_ raw: String, thread: String?) async throws {
        let b = "emailer-upload-\(UUID().uuidString)"
        let meta = try JSONEncoder().encode(["threadId": thread])
        var body = Data("--\(b)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8) + meta
        body += Data("\r\n--\(b)\r\nContent-Type: message/rfc822\r\n\r\n\(raw)\r\n--\(b)--\r\n".utf8)
        var req = URLRequest(url: URL(string: "https://gmail.googleapis.com/upload/gmail/v1/users/me/messages/send?uploadType=multipart")!)
        req.httpMethod = "POST"
        req.setValue("multipart/related; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        _ = try await authed(req)
    }

    /// A file's bytes. Small files already came with the message.
    func file(_ a: Attachment) async throws -> Data {
        if let d = a.data { return d }
        guard let id = a.id else { return Data() }
        struct Body: Decodable { let data: String }
        let b: Body = try await get("/messages/\(a.message)/attachments/\(id)", [])
        return Data(base64url: b.data) ?? Data()
    }

    /// Adds and removes labels on every message in a thread.
    func modify(_ thread: String, add: [String] = [], remove: [String] = []) async throws {
        struct Modify: Encodable { let addLabelIds: [String]; let removeLabelIds: [String] }
        try await postJSON("/threads/\(thread)/modify", Modify(addLabelIds: add, removeLabelIds: remove))
    }

    /// Moves a thread to Trash, where Gmail keeps it for 30 days, or back out.
    func trash(_ thread: String, undo: Bool = false) async throws {
        try await postJSON("/threads/\(thread)/\(undo ? "untrash" : "trash")", [String: String]())
    }
}

/// The display name from a From header, or the address when there is none.
func senderName(_ from: String) -> String {
    let from = from.trimmingCharacters(in: .whitespaces)
    if let lt = from.firstIndex(of: "<") {
        let name = from[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
    }
    return from.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
}
