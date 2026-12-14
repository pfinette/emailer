import Foundation

// What Telex sends. The plain part is the markdown as typed, the HTML part is
// light markup with no font, size or color. Both end in the sign-off, then the
// quoted mail in Gmail's own format, so Gmail folds it away.

/// The mail a reply quotes.
struct Quote: Equatable {
    /// "On Mon, Dec 14, 2026 at 9:41 AM Lena <lena@esade.edu> wrote:"
    let attribution: String
    let text: String
    /// The quoted mail's own HTML, or nil for a plain mail.
    let html: String?

    init(_ l: Letter) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, MMM d, yyyy 'at' h:mm a"
        attribution = "On \(f.string(from: l.at)) \(l.from) wrote:"
        text = l.text ?? ""
        html = l.html
    }
}

enum Outgoing {
    /// The lines of signature.txt, without trailing blank lines. No file, no sign-off.
    static func signOff(_ file: String) -> [String] {
        let lines = trimmed(file)
        return lines.isEmpty ? [] : lines.components(separatedBy: "\n")
    }

    /// The body without trailing blank lines, then exactly one empty line and the sign-off, if there is one.
    static func signed(_ body: String, _ signOff: [String]) -> [String] {
        let b = trimmed(body)
        let lines = b.isEmpty ? [] : b.components(separatedBy: "\n")
        return lines.isEmpty || signOff.isEmpty ? lines + signOff : lines + [""] + signOff
    }

    private static func trimmed(_ s: String) -> String {
        var s = s.replacingOccurrences(of: "\r\n", with: "\n")
        while s.last?.isWhitespace == true { s.removeLast() }
        return s
    }

    static func plain(_ body: String, _ signOff: [String], quote: Quote? = nil) -> String {
        var lines = signed(body, signOff)
        if let q = quote {
            let quoted = trimmed(q.text).components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }
            lines += ["", q.attribution] + quoted
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Gmail's quote markup, so the recipient's Gmail folds the quote behind "...".
    static func quoted(_ q: Quote) -> String {
        let inner = q.html.map(bodyOf) ?? escape(trimmed(q.text)).replacingOccurrences(of: "\n", with: "<br>")
        return "<br><div class=\"gmail_quote\"><div dir=\"ltr\" class=\"gmail_attr\">\(escape(q.attribution))<br></div>"
            + "<blockquote class=\"gmail_quote\" style=\"margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex\">"
            + inner + "</blockquote></div>"
    }

    /// What sits inside <body>, without style and script blocks, so the quoted mail can't restyle the reply.
    static func bodyOf(_ html: String) -> String {
        var s = html
        if let open = s.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]) { s = String(s[open.upperBound...]) }
        if let close = s.range(of: "</body>", options: [.caseInsensitive, .backwards]) { s = String(s[..<close.lowerBound]) }
        for tag in ["style", "script"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s
    }

    /// One div per line, as Gmail writes its own mail, and "- " lines as a list.
    static func html(_ body: String, _ signOff: [String]) -> String {
        var out = ""
        var inList = false
        for line in signed(body, signOff) {
            let item = line.hasPrefix("- ")
            if item != inList {
                out += item ? "<ul>" : "</ul>"
                inList = item
            }
            if item {
                out += "<li>\(inline(String(line.dropFirst(2))))</li>"
            } else if line.allSatisfy(\.isWhitespace) {
                out += "<div><br></div>"
            } else {
                out += "<div>\(inline(line))</div>"
            }
        }
        return out + (inList ? "</ul>" : "")
    }

    /// Bold, italic and links from Foundation's markdown parser. Everything else stays text.
    static func inline(_ s: String) -> String {
        guard let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return escape(s)
        }
        var out = ""
        for run in a.runs {
            var t = escape(String(a[run.range].characters))
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.emphasized) { t = "<i>\(t)</i>" }
            if intent.contains(.stronglyEmphasized) { t = "<b>\(t)</b>" }
            if let url = run.link { t = "<a href=\"\(escape(url.absoluteString))\">\(t)</a>" }
            out += t
        }
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// A header value with line breaks flattened, so nothing typed can start a new header.
    /// Plain ASCII stays as is; anything else becomes RFC 2047 encoded words of at most 45 bytes.
    static func word(_ s: String) -> String {
        let s = s.components(separatedBy: .newlines).joined(separator: " ")
        if s.allSatisfy(\.isASCII) { return s }
        var chunks = [""]
        for ch in s {
            if chunks[chunks.count - 1].utf8.count + String(ch).utf8.count > 45 { chunks.append("") }
            chunks[chunks.count - 1].append(ch)
        }
        return chunks.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    static func address(_ a: Address) -> String {
        guard !a.name.isEmpty else { return a.email }
        guard a.name.allSatisfy(\.isASCII) else { return "\(word(a.name)) <\(a.email)>" }
        let quoted = word(a.name).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(quoted)\" <\(a.email)>"
    }

    /// The whole RFC 5322 message, ready for Gmail's send call. Without `from` there is no From header,
    /// so Gmail fills in the account's own name and address. Gmail delivers Bcc and drops the header.
    static func mime(to: [Address], cc: [Address], bcc: [Address] = [], from: Address? = nil, subject: String, body: String, signOff: [String],
                     quote: Quote? = nil, inReplyTo: String = "", references: String = "", boundary: String = "telex-\(UUID().uuidString)") -> String {
        var h = from.map { ["From: \(address($0))"] } ?? []
        h.append("To: \(to.map(address).joined(separator: ",\r\n "))")
        if !cc.isEmpty { h.append("Cc: \(cc.map(address).joined(separator: ",\r\n "))") }
        if !bcc.isEmpty { h.append("Bcc: \(bcc.map(address).joined(separator: ",\r\n "))") }
        h.append("Subject: \(word(subject))")
        let parent = word(inReplyTo).trimmingCharacters(in: .whitespaces)
        if !parent.isEmpty {
            h.append("In-Reply-To: \(parent)")
            h.append("References: \((word(references) + " " + parent).trimmingCharacters(in: .whitespaces))")
        }
        h += ["MIME-Version: 1.0", "Content-Type: multipart/alternative; boundary=\"\(boundary)\""]
        func part(_ type: String, _ s: String) -> String {
            "--\(boundary)\r\nContent-Type: \(type); charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"
                + Data(s.utf8).base64EncodedString(options: .lineLength76Characters) + "\r\n"
        }
        return h.joined(separator: "\r\n") + "\r\n\r\n" + part("text/plain", plain(body, signOff, quote: quote))
            + part("text/html", html(body, signOff) + (quote.map(quoted) ?? "")) + "--\(boundary)--\r\n"
    }
}

/// ⌘B, ⌘I and ⌘K in the composer.
enum Mark {
    case bold, italic, link

    var marks: (open: String, close: String) {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("*", "*")
        case .link: ("[", "]()")
        }
    }

    /// Wraps the characters lo..<hi. Bold and italic keep the same text selected, or put an empty
    /// selection between the marks. A link leaves the caret between its parentheses, ready for the URL.
    func apply(_ s: String, _ lo: Int, _ hi: Int) -> (text: String, lo: Int, hi: Int) {
        let (open, close) = marks
        let a = s.index(s.startIndex, offsetBy: lo)
        let b = s.index(s.startIndex, offsetBy: hi)
        let text = String(s[..<a]) + open + String(s[a..<b]) + close + String(s[b...])
        if self == .link {
            let caret = hi + open.count + 2
            return (text, caret, caret)
        }
        return (text, lo + open.count, hi + open.count)
    }
}
