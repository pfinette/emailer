import Foundation

// What Emailer sends. The plain part is the markdown as typed, the HTML part is
// light markup with no font, size or color. Both end in the sign-off, then the
// footer under "-- " when there is one, then the quoted mail in Gmail's own
// format, so Gmail folds it away.

/// The mail a reply quotes or a forward carries.
struct Quote: Equatable, Codable {
    /// "On Mon, Dec 14, 2026 at 9:41 AM Lena <lena@esade.edu> wrote:", or a forward's header lines.
    let attribution: String
    let text: String
    /// The quoted mail's own HTML, or nil for a plain mail.
    let html: String?
    /// A forward sits under Gmail's "Forwarded message" lines, unindented.
    var forward = false

    init(_ l: Letter, forward: Bool = false) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, MMM d, yyyy 'at' h:mm a"
        let when = f.string(from: l.at)
        attribution = forward
            ? (["---------- Forwarded message ---------", "From: \(l.from)", "Date: \(when)", "Subject: \(l.subject)", "To: \(l.to)"]
                + (l.cc.isEmpty ? [] : ["Cc: \(l.cc)"])).joined(separator: "\n")
            : "On \(when) \(l.from) wrote:"
        text = l.text ?? ""
        html = l.html
        self.forward = forward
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

    static func plain(_ body: String, _ signOff: [String], footer: [String] = [], quote: Quote? = nil) -> String {
        var lines = signed(body, signOff)
        // Plain text can't hide a link, so each one shows its address after the words.
        if !footer.isEmpty {
            lines += ["", "-- "] + footer.map {
                $0.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)\s]+)\)"#, with: "$1 <$2>", options: .regularExpression)
            }
        }
        if let q = quote {
            let text = trimmed(q.text).components(separatedBy: "\n")
            lines += q.forward
                ? ["", ""] + q.attribution.components(separatedBy: "\n") + [""] + text
                : ["", q.attribution] + text.map { $0.isEmpty ? ">" : "> \($0)" }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Gmail's quote markup, so the recipient's Gmail folds the quote behind "...".
    static func quoted(_ q: Quote) -> String {
        let inner = q.html.flatMap(clean) ?? escape(trimmed(q.text)).replacingOccurrences(of: "\n", with: "<br>")
        let attr = escape(q.attribution).replacingOccurrences(of: "\n", with: "<br>")
        if q.forward {
            return "<br><br><div class=\"gmail_quote\"><div dir=\"ltr\" class=\"gmail_attr\">\(attr)<br></div><br><br>\(inner)</div>"
        }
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

    /// The quoted mail's body, parsed and written out again, so every tag it opens closes inside the quote
    /// and a stray close can't end the quote early. Style blocks, scripts, frames, forms and head elements go,
    /// so the quoted mail can't restyle or hide the reply above it. Nil when it doesn't parse.
    static func clean(_ html: String) -> String? {
        let doc = #"<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8"></head><body>"#
            + bodyOf(html) + "</body></html>"
        guard let x = try? XMLDocument(data: Data(doc.utf8), options: [.documentTidyHTML]),
              let root = x.rootElement(), let body = first("body", in: root) else { return nil }
        return (body.children ?? []).map(serialize).joined()
    }

    private static let dropped: Set<String> = ["style", "script", "link", "meta", "base", "title", "head", "iframe", "frame", "object", "embed", "form"]
    private static let void: Set<String> = ["area", "br", "col", "hr", "img", "input", "source", "track", "wbr"]

    private static func first(_ name: String, in e: XMLElement) -> XMLElement? {
        if e.localName?.lowercased() == name { return e }
        for case let c as XMLElement in e.children ?? [] {
            if let hit = first(name, in: c) { return hit }
        }
        return nil
    }

    /// Text escaped, elements with their attributes and an end tag. An element with an odd name,
    /// such as Outlook's o:p, gives up its tag and keeps its content. Comments go.
    private static func serialize(_ n: XMLNode) -> String {
        switch n.kind {
        case .text:
            return escape(n.stringValue ?? "")
        case .element:
            guard let e = n as? XMLElement else { return "" }
            let name = (e.localName ?? "").lowercased()
            if dropped.contains(name) { return "" }
            var inner = (e.children ?? []).map(serialize).joined()
            // Tidy ends a block's last text with a newline the mail didn't have.
            if e.children?.last?.kind == .text, inner.hasSuffix("\n") { inner.removeLast() }
            guard plain(name) else { return inner }
            let attrs = (e.attributes ?? []).compactMap { a -> String? in
                guard let k = a.localName?.lowercased(), plain(k), !k.hasPrefix("on") else { return nil }
                return " \(k)=\"\(escape(a.stringValue ?? ""))\""
            }
            let open = "<\(name)\(attrs.joined())>"
            return void.contains(name) ? open : open + inner + "</\(name)>"
        default:
            return ""
        }
    }

    private static func plain(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// One div per line, as Gmail writes its own mail. "- " and "1. " lines become lists, nested by
    /// two spaces of indent, as the composer's Tab makes them.
    static func html(_ body: String, _ signOff: [String]) -> String {
        var out = ""
        var open: [String] = []
        for line in signed(body, signOff) {
            guard let m = ListEdit.item.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
                while let tag = open.popLast() { out += "</\(tag)>" }
                out += line.allSatisfy(\.isWhitespace) ? "<div><br></div>" : "<div>\(inline(line))</div>"
                continue
            }
            let ns = line as NSString
            let indent = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "\t", with: "  ").count
            let tag = m.range(at: 2).location == NSNotFound ? "ol" : "ul"
            let depth = min(indent / 2 + 1, open.count + 1)
            while open.count > depth { out += "</\(open.removeLast())>" }
            if open.count == depth, open.last != tag { out += "</\(open.removeLast())>" }
            if open.count < depth { out += "<\(tag)>"; open.append(tag) }
            out += "<li>\(inline(ns.substring(from: m.range.length)))</li>"
        }
        while let tag = open.popLast() { out += "</\(tag)>" }
        return out
    }

    /// The footer in grey, links included, under Gmail's signature class.
    static func footerHTML(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        let grey = "color:#6b6b76"
        let rows = (["-- "] + lines).map { "<div>" + inline($0).replacingOccurrences(of: "<a href=", with: "<a style=\"\(grey)\" href=") + "</div>" }
        return "<div><br></div><div class=\"gmail_signature\" style=\"\(grey)\">" + rows.joined() + "</div>"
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
    /// Files must carry their bytes. With files the message is multipart/mixed around the two text parts.
    static func mime(to: [Address], cc: [Address], bcc: [Address] = [], from: Address? = nil, subject: String, body: String, signOff: [String],
                     footer: [String] = [], quote: Quote? = nil, files: [Attachment] = [], inReplyTo: String = "", references: String = "",
                     boundary: String = "emailer-\(UUID().uuidString)") -> String {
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
        h.append("MIME-Version: 1.0")
        func part(_ type: String, _ s: String) -> String {
            "--\(boundary)\r\nContent-Type: \(type); charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"
                + Data(s.utf8).base64EncodedString(options: .lineLength76Characters) + "\r\n"
        }
        let alt = "Content-Type: multipart/alternative; boundary=\"\(boundary)\"\r\n\r\n" + part("text/plain", plain(body, signOff, footer: footer, quote: quote))
            + part("text/html", html(body, signOff) + footerHTML(footer) + (quote.map(quoted) ?? "")) + "--\(boundary)--\r\n"
        guard !files.isEmpty else { return h.joined(separator: "\r\n") + "\r\n" + alt }
        let mix = "mixed-" + boundary
        var out = h.joined(separator: "\r\n") + "\r\nContent-Type: multipart/mixed; boundary=\"\(mix)\"\r\n\r\n--\(mix)\r\n" + alt
        for f in files {
            let name = word(f.name).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let type = f.type.allSatisfy { $0.isLetter || $0.isNumber || "/.+-".contains($0) } ? f.type : "application/octet-stream"
            out += "--\(mix)\r\nContent-Type: \(type); name=\"\(name)\"\r\nContent-Disposition: attachment; filename=\"\(name)\"\r\n"
                + "Content-Transfer-Encoding: base64\r\n\r\n" + (f.data ?? Data()).base64EncodedString(options: .lineLength76Characters) + "\r\n"
        }
        return out + "--\(mix)--\r\n"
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
    /// Offsets count UTF-16 units, as NSTextView's ranges do.
    func apply(_ s: String, _ lo: Int, _ hi: Int) -> (text: String, lo: Int, hi: Int) {
        let (open, close) = marks
        let ns = s as NSString, r = NSRange(location: lo, length: hi - lo)
        let text = ns.replacingCharacters(in: r, with: open + ns.substring(with: r) + close)
        let o = (open as NSString).length
        if self == .link {
            let caret = hi + o + 2
            return (text, caret, caret)
        }
        return (text, lo + o, hi + o)
    }
}

/// Return and Tab on list lines, from nv. Plain text in, one replacement out, so it tests without a view.
enum ListEdit {
    struct Edit: Equatable {
        let range: NSRange
        let text: String
        let caret: Int
    }

    /// Indent, then `-`, `*`, `+`, `1.` or `1)`, and the space after.
    static let item = try! NSRegularExpression(pattern: #"^([ \t]*)(?:([-*+])|(\d{1,9})([.)]))[ \t]+"#)

    /// Return at `caret`. Continues the list, splitting the line at the caret, or clears an item
    /// that has no text. Nil means a plain newline.
    static func newline(in text: String, at caret: Int) -> Edit? {
        let (line, s) = line(in: text, at: caret)
        guard let m = item.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)) else { return nil }
        let number = m.range(at: 3).location == NSNotFound ? nil : Int(s.substring(with: m.range(at: 3)))
        let marker = number.map { "\($0 + 1)" + s.substring(with: m.range(at: 4)) } ?? s.substring(with: m.range(at: 2))
        let next = s.substring(with: m.range(at: 1)) + marker + " "
        // On the indent or the marker, Return is a plain newline.
        guard caret >= line.location + m.range.length else { return nil }
        if s.substring(from: m.range.length).trimmingCharacters(in: .whitespaces).isEmpty {
            return Edit(range: line, text: "", caret: line.location)
        }
        return Edit(range: NSRange(location: caret, length: 0), text: "\n" + next, caret: caret + 1 + (next as NSString).length)
    }

    /// Tab or ⇧Tab anywhere on a list item shifts the line by two spaces. Nil leaves the key to AppKit.
    static func indent(in text: String, at caret: Int, outdent: Bool) -> Edit? {
        let (line, s) = line(in: text, at: caret)
        guard item.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)) != nil else { return nil }
        guard outdent else { return Edit(range: NSRange(location: line.location, length: 0), text: "  ", caret: caret + 2) }
        let lead = s.hasPrefix("\t") ? 1 : (s.hasPrefix("  ") ? 2 : (s.hasPrefix(" ") ? 1 : 0))
        guard lead > 0 else { return nil }
        return Edit(range: NSRange(location: line.location, length: lead), text: "", caret: max(line.location, caret - lead))
    }

    /// The line holding `i`, without its line break.
    private static func line(in text: String, at i: Int) -> (NSRange, NSString) {
        let ns = text as NSString
        var start = 0, end = 0
        ns.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: i, length: 0))
        let r = NSRange(location: start, length: end - start)
        return (r, ns.substring(with: r) as NSString)
    }
}
