import Foundation

// A whole message and the thread it belongs to, read in full. Both live in
// memory only.

struct Letter: Sendable, Equatable {
    var id = ""
    var thread = ""
    var from = ""
    var replyTo = ""
    var to = ""
    var cc = ""
    var subject = ""
    var messageID = ""
    var references = ""
    /// Sent to a list, as newsletters and notices are. Their HTML is the mail; their text part is an afterthought.
    var bulk = false
    /// The mail's List-Unsubscribe and List-Unsubscribe-Post headers, for X.
    var unsubscribe = ""
    var unsubscribePost = ""
    var at = Date(timeIntervalSince1970: 0)
    var text: String?
    var html: String?
    var attachments: [Attachment] = []
    var labels: Set<String> = []
    /// Gmail's first line of the body, as plain text.
    var snippet = ""
}

extension Letter {
    /// Sent mail, or mail from one of my addresses. `me` holds lowercased addresses.
    func mine(_ me: Set<String>) -> Bool {
        labels.contains("SENT") || addresses(from).contains { me.contains($0.email.lowercased()) }
    }
}

/// A file on a message, or one attached from disk. Gmail sends small files inline and larger ones by id.
struct Attachment: Sendable, Equatable, Codable {
    var name: String
    var type: String
    /// The message it came on, for Gmail's attachment call. Empty for a file from disk.
    var message = ""
    var id: String?
    var data: Data?

    /// Drafts keep the bytes in a file of their own.
    private enum CodingKeys: CodingKey { case name, type, message, id }
}

/// A Gmail thread: its messages oldest first, without drafts and trashed messages.
struct Conversation: Identifiable, Equatable, Sendable {
    let id: String
    /// Changes whenever anything in the thread does, so an unchanged thread is never read twice.
    var history: String
    var letters: [Letter]

    var unread: Bool { letters.contains { $0.labels.contains("UNREAD") } }
    var starred: Bool { letters.contains { $0.labels.contains("STARRED") } }
    var subject: String { letters.first?.subject ?? "" }
    var at: Date { letters.last?.at ?? .distantPast }

    /// Nil when nothing is left to show.
    init?(id: String, history: String, messages: [GmailMessage]) {
        let keep = messages.map(Letter.init).filter { $0.labels.isDisjoint(with: ["DRAFT", "TRASH"]) }
        guard !keep.isEmpty else { return nil }
        self.init(id: id, history: history, letters: keep.sorted { $0.at < $1.at })
    }

    init(id: String, history: String, letters: [Letter]) {
        self.id = id
        self.history = history
        self.letters = letters
    }

    /// Adds or takes a label off every message, as Gmail's thread calls do.
    mutating func label(_ name: String, _ on: Bool) {
        for i in letters.indices {
            if on { letters[i].labels.insert(name) } else { letters[i].labels.remove(name) }
        }
    }

    /// Everyone who wrote, in order of first message, "me" for my own mail. First names when there are several.
    func senders(me: Set<String>) -> String {
        var seen: [String] = []
        for l in letters {
            let name = l.mine(me) ? "me" : senderName(l.from)
            if !seen.contains(name) { seen.append(name) }
        }
        guard seen.count > 1 else { return seen.first ?? "" }
        return seen.prefix(3).map { String($0.split(separator: " ").first ?? "") }.joined(separator: ", ")
    }
}

/// Gmail's message resource in `format=full`.
struct GmailMessage: Decodable {
    struct Header: Decodable { let name: String; let value: String }
    struct Body: Decodable { let data: String?; let attachmentId: String? }
    struct Part: Decodable {
        let mimeType: String?
        let filename: String?
        let headers: [Header]?
        let body: Body?
        let parts: [Part]?
    }

    let id: String
    let threadId: String?
    let labelIds: [String]?
    let snippet: String?
    let internalDate: String?
    let payload: Part?
}

private func header(_ headers: [GmailMessage.Header]?, _ name: String) -> String {
    headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
}

extension Letter {
    init(_ m: GmailMessage) {
        id = m.id
        thread = m.threadId ?? m.id
        at = Date(timeIntervalSince1970: (Double(m.internalDate ?? "") ?? 0) / 1000)
        let h = m.payload?.headers
        from = header(h, "From")
        replyTo = header(h, "Reply-To")
        to = header(h, "To")
        cc = header(h, "Cc")
        subject = header(h, "Subject")
        messageID = header(h, "Message-ID")
        references = header(h, "References")
        unsubscribe = header(h, "List-Unsubscribe")
        unsubscribePost = header(h, "List-Unsubscribe-Post")
        bulk = !unsubscribe.isEmpty
        labels = Set(m.labelIds ?? [])
        // Gmail sends the snippet HTML-escaped.
        snippet = [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
            .reduce(m.snippet ?? "") { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        if let p = m.payload { take(p) }
    }

    /// The first plain and the first HTML body win. Any part with a file name is an attachment.
    private mutating func take(_ p: GmailMessage.Part) {
        let type = (p.mimeType ?? "").lowercased()
        if let name = p.filename, !name.isEmpty {
            attachments.append(Attachment(name: name, type: type.isEmpty ? "application/octet-stream" : type, message: id,
                                          id: p.body?.attachmentId, data: p.body?.data.flatMap { Data(base64url: $0) }))
        } else if let data = p.body?.data, let bytes = Data(base64url: data) {
            let s = decode(bytes, charset: charset(header(p.headers, "Content-Type")))
            if type == "text/plain", text == nil { text = s }
            if type == "text/html", html == nil { html = s }
        }
        p.parts?.forEach { take($0) }
    }
}

/// The charset parameter of a Content-Type header, or "" when there is none.
func charset(_ contentType: String) -> String {
    guard let r = contentType.range(of: "charset=", options: .caseInsensitive) else { return "" }
    return contentType[r.upperBound...].prefix { $0 != ";" }.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
}

/// Bytes in their declared charset. UTF-8 when the charset is missing or unknown.
func decode(_ bytes: Data, charset: String) -> String {
    let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
    if !charset.isEmpty, cf != kCFStringEncodingInvalidId,
       let s = String(data: bytes, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) {
        return s
    }
    return String(decoding: bytes, as: UTF8.self)
}

extension Data {
    init?(base64url s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        self.init(base64Encoded: b)
    }
}

struct Address: Equatable, Sendable, Codable {
    let name: String
    /// Empty when the piece held no usable address.
    let email: String

    var display: String { shown(name, email) }
}

/// "Name <email>" as typed into To. A name with a comma, such as "Enriquez, Sheila", is quoted,
/// or the field would split it into two people with no address.
func shown(_ name: String, _ email: String) -> String {
    if name.isEmpty { return email }
    let clean = name.replacingOccurrences(of: "\"", with: "")
    return clean.contains(where: { ",;<>@()".contains($0) }) ? "\"\(clean)\" <\(email)>" : "\(clean) <\(email)>"
}

/// An address header, or what someone typed into To, split on commas outside quotes and angle brackets.
/// Pieces without a usable address come back with an empty email, so a send can refuse them.
func addresses(_ s: String) -> [Address] {
    var pieces: [String] = []
    var cur = ""
    var quoted = false
    var angled = false
    for ch in s {
        switch ch {
        case "\"": quoted.toggle()
        case "<" where !quoted: angled = true
        case ">" where !quoted: angled = false
        case "," where !quoted && !angled, ";" where !quoted && !angled:
            pieces.append(cur)
            cur = ""
            continue
        default: break
        }
        cur.append(ch)
    }
    pieces.append(cur)

    return pieces.compactMap { raw in
        let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return nil }
        if let lt = p.lastIndex(of: "<"), let gt = p.lastIndex(of: ">"), lt < gt {
            let name = p[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).trimmingCharacters(in: .whitespaces)
            let email = String(p[p.index(after: lt)..<gt]).trimmingCharacters(in: .whitespaces)
            return Address(name: name, email: usable(email) ? email : "")
        }
        return usable(p) ? Address(name: "", email: p) : Address(name: p, email: "")
    }
}

/// One @ with something on both sides, and nothing that could break a header.
private func usable(_ email: String) -> Bool {
    let parts = email.split(separator: "@", omittingEmptySubsequences: false)
    return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
        && !email.contains { $0.isWhitespace || "<>\",;()".contains($0) }
}

/// Reply all: the sender (or Reply-To) and everyone on To, then everyone on Cc.
/// Drops the not-me addresses and repeats. With no one left on To, Cc moves up.
func replyAll(_ l: Letter, notMe: Set<String>) -> (to: [Address], cc: [Address]) {
    var seen = notMe
    func keep(_ list: [Address]) -> [Address] {
        list.filter { !$0.email.isEmpty && seen.insert($0.email.lowercased()).inserted }
    }
    let to = keep(addresses(l.replyTo.isEmpty ? l.from : l.replyTo) + addresses(l.to))
    let cc = keep(addresses(l.cc))
    return to.isEmpty ? (cc, []) : (to, cc)
}

/// Reply: the sender, or Reply-To. To my own message, everyone it went to. When that leaves no one,
/// as with a test mail between two of my own addresses, the sender after all.
func replyOne(_ l: Letter, notMe: Set<String>) -> [Address] {
    let from = addresses(l.replyTo.isEmpty ? l.from : l.replyTo).filter { !$0.email.isEmpty }
    let mine = from.allSatisfy { notMe.contains($0.email.lowercased()) }
    var seen = notMe
    let out = (mine ? addresses(l.to) : from).filter { !$0.email.isEmpty && seen.insert($0.email.lowercased()).inserted }
    return out.isEmpty ? from : out
}

/// The address a reply goes out from: the one of mine the mail was sent to, or that my own mail went out from.
/// Nil means the account's own address. `aliases` maps my lowercased addresses to the name each sends under.
func replyFrom(_ l: Letter, aliases: [String: String], account: String) -> Address? {
    let me = Set(aliases.keys)
    let candidates = l.mine(me) ? addresses(l.from) : addresses(l.to) + addresses(l.cc)
    guard let a = candidates.first(where: { me.contains($0.email.lowercased()) }),
          a.email.lowercased() != account.lowercased() else { return nil }
    return Address(name: aliases[a.email.lowercased()] ?? "", email: a.email)
}

/// The addresses reply all never writes to: the account itself and each line of not-me.txt.
func notMe(account: String, file: String) -> Set<String> {
    let lines = file.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    return Set(lines.filter { !$0.isEmpty && !$0.hasPrefix("#") } + [account.lowercased()])
}
