import Foundation

// Drafts on disk, so quitting, a crash or a reinstall loses nothing. Each draft has a folder of its own
// with its text in draft.json and the files you attached beside it. The folder goes once the mail is
// sent or discarded.

/// What a draft's folder holds, apart from the attached files' bytes.
struct SavedDraft: Codable {
    var to, cc, bcc, subject, body: String
    var parent: Draft.Parent?
    var quote: Quote?
    var from: Address?
    var signOff, footer: [String]
    var files: [Attachment]
    var error: String?
    /// The mail was on its way to Gmail when this was written, so it may have gone out.
    var sending: Bool
}

@MainActor
struct DraftStore {
    static let unsure = "Emailer closed while this was sending. Check Sent before you send it again."

    let dir: URL

    private func folder(_ d: Draft) -> URL { dir.appending(path: d.id) }

    /// Writes the draft. Attached files are written only when the list changed, since they can run to 25 MB.
    func save(_ d: Draft, sending: Bool = false) throws {
        let f = folder(d)
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        if d.filesChanged {
            for (i, a) in d.files.enumerated() { try a.data?.write(to: f.appending(path: "file-\(i)"), options: .atomic) }
        }
        let s = SavedDraft(to: d.to, cc: d.cc, bcc: d.bcc, subject: d.subject, body: d.body, parent: d.parent, quote: d.quote, from: d.from,
                           signOff: d.signOff, footer: d.footer, files: d.files, error: d.error, sending: sending)
        try JSONEncoder().encode(s).write(to: f.appending(path: "draft.json"), options: .atomic)
        d.filesChanged = false
    }

    func remove(_ d: Draft) { try? FileManager.default.removeItem(at: folder(d)) }

    /// Every draft on disk, oldest first. A folder that can't be read stays where it is.
    func load() -> [Draft] {
        let found = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let read = found.compactMap { f -> (Date, Draft)? in
            let json = f.appending(path: "draft.json")
            guard let data = try? Data(contentsOf: json), let s = try? JSONDecoder().decode(SavedDraft.self, from: data) else { return nil }
            let d = Draft(id: f.lastPathComponent)
            d.to = s.to
            d.cc = s.cc
            d.bcc = s.bcc
            d.subject = s.subject
            d.body = s.body
            d.parent = s.parent
            d.quote = s.quote
            d.from = s.from
            d.signOff = s.signOff
            d.footer = s.footer
            // A forward's own files have an id and come from Gmail when it is sent.
            d.files = s.files.enumerated().compactMap { i, a in
                var a = a
                if a.id != nil { return a }
                a.data = try? Data(contentsOf: f.appending(path: "file-\(i)"))
                return a.data == nil ? nil : a
            }
            let lost = s.files.count - d.files.count
            d.error = s.sending ? Self.unsure : lost > 0 ? "A file is missing. Attach it again." : s.error
            d.filesChanged = lost > 0
            let at = (try? json.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (at ?? .distantPast, d)
        }
        return read.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
