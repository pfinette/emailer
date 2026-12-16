import Foundation
import GmailKit

// Emailer Mini's Gmail calls, on top of GmailKit: list unread inbox mail and check it is still waiting.

enum Paths {
    static let dir: URL = {
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        let dir = config.appendingPathComponent("emailer-mini")
        // Dart Mini's folder, from before the rename, moves over once. It fails harmlessly after that.
        try? FileManager.default.moveItem(at: config.appendingPathComponent("dart-mini"), to: dir)
        return dir
    }()
    static let client = dir.appendingPathComponent("client.json")
    static let state = dir.appendingPathComponent("state.json")

    /// Makes the folder if needed and keeps it owner-only, so no file in it is open to other users.
    static func ensure(_ folder: URL = dir) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }
}

extension Keychain {
    /// Emailer Mini's read-only sign-in. Dart Mini's, from before the rename, moves over once.
    static let app = Keychain(service: "local.emailermini.readonly", old: "local.dartmini.readonly")
    /// Older sign-ins with full Gmail access, deleted at launch.
    static let retired = [Keychain(service: "local.dartmini"), Keychain(service: "local.darty")]
}

extension Gmail {
    /// Ids of unread inbox mail that arrived in [after, before), newest first.
    func unread(after: Date, before: Date) async throws -> [String] {
        struct Ref: Decodable { let id: String }
        struct List: Decodable { let messages: [Ref]? }
        // shortcut: one page of 100, enough for an hour of mail; page through if a round ever tops it.
        let q = "in:inbox is:unread after:\(Int(after.timeIntervalSince1970)) before:\(Int(before.timeIntervalSince1970))"
        let list: List = try await get("/messages", [.init(name: "q", value: q), .init(name: "maxResults", value: "100")])
        return (list.messages ?? []).map(\.id)
    }

    /// The ids still unread in the inbox, in one call however many wait. Mail read, archived or deleted
    /// in Emailer or Gmail drops out, and so does the dot.
    func stillUnread(_ ids: [String]) async throws -> Set<String> {
        struct Ref: Decodable { let id: String }
        struct List: Decodable { let messages: [Ref]?; let nextPageToken: String? }
        // Labels, not a search, so a mail read a second ago already shows as read.
        let l: List = try await get("/messages", [.init(name: "labelIds", value: "INBOX"), .init(name: "labelIds", value: "UNREAD"),
                                                  .init(name: "maxResults", value: "500")])
        // A full page may have left some out, so then every id still counts as waiting.
        return l.nextPageToken != nil ? Set(ids) : Set(ids).intersection((l.messages ?? []).map(\.id))
    }
}
