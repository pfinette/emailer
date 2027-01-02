import Foundation

// A thread as one web page, newest mail on top. The newest and any unread mail
// are open; the rest fold to one line. HTML mail sits on a white sheet in a
// sandboxed frame, so its styles stay inside it. Quoted tails fold to "···".

enum Page {
    /// `me` holds my addresses, lowercased.
    /// `pick` marks the mail N and P landed on, opens it and scrolls to it. R, A and F answer that one.
    static func html(_ c: Conversation, me: Set<String>, flip: Bool = false, pick: String? = nil) -> String {
        let newest = c.letters.last?.id
        let mails = c.letters.reversed().map { l in
            let open = l.id == newest || l.id == pick || l.labels.contains("UNREAD")
            let files = l.attachments.isEmpty ? "" : "<div class=meta>Attachments: " + l.attachments.indices.map { i in
                "<a href=\"emailer-file:\(e(l.id))/\(i)\">\(e(l.attachments[i].name))</a>"
            }.joined(separator: ", ") + "</div>"
            let head = recipients(l, me) + files
            return "<details class=\"m\(l.id == pick ? " pick" : "")\"\(open ? " open" : "")><summary><span class=from>\(e(l.mine(me) ? "me" : senderName(l.from)))</span>"
                + "<span class=snip>\(e(preview(l)))</span><span class=when>\(e(when(l.at)))</span></summary>"
                + (head.isEmpty ? "" : "<div class=head>\(head)</div>")
                + body(l, flip: flip) + "</details>"
        }
        return "<!doctype html><meta charset=utf-8><style>\(css)</style><main class=wrap>" + mails.joined() + "</main>"
    }

    /// Each mail's body, built once. Gmail never changes a message, so its id names its body.
    /// Tests reuse ids, so the key also carries what the body depends on.
    nonisolated(unsafe) private static let bodies: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 1000
        return c
    }()

    private static func body(_ l: Letter, flip: Bool = false) -> String {
        let key = "\(l.id)/\(flip)/\(l.bulk)/\(l.text?.utf8.count ?? -1)/\(l.html?.utf8.count ?? -1)/\(l.attachments.count)" as NSString
        if let b = bodies.object(forKey: key) { return b as String }
        let b = build(l, flip: flip)
        bodies.setObject(b as NSString, forKey: key)
        return b
    }

    /// Builds these threads' bodies off the main thread, so opening one only joins finished pieces.
    /// A long thread's links and a newsletter's HTML take tens of milliseconds.
    static func prepare(_ cs: [Conversation]) {
        Task.detached(priority: .utility) { for c in cs { for l in c.letters { _ = body(l) } } }
    }

    /// Plain text reads best for mail people write, signature tables and all. Mail sent to a list shows its
    /// HTML, and so does mail whose text part is a stub of what the HTML says.
    /// With `flip`, a mail that has both shows the one Emailer didn't pick.
    private static func build(_ l: Letter, flip: Bool) -> String {
        if let t = l.text, (!l.bulk && !stub(t, of: l.html)) != (flip && l.html != nil) { return "<div class=text>\(renderedText(t))</div>" }
        // No allow-scripts: the frame runs nothing. Same origin lets Emailer write the mail in and size the frame.
        if let h = l.html, !blank(h) { return "<iframe sandbox=\"allow-same-origin allow-popups allow-popups-to-escape-sandbox\" data-mail=\"\(e(h))\"></iframe>" }
        return "<div class=\"text none\">\(l.attachments.isEmpty ? "No text." : "No text, only the files above.")</div>"
    }

    /// A text part with less than half the words of its HTML, such as "View this mail in your browser".
    static func stub(_ t: String, of h: String?) -> Bool {
        let words = { (s: String) in s.split(whereSeparator: \.isWhitespace).count }
        guard let h else { return words(t) == 0 }
        let seen = Outgoing.bodyOf(h)
            .replacingOccurrences(of: "<(style|script)[^>]*>[\\s\\S]*?</\\1>|<[^>]*>|&[a-z#0-9]+;", with: " ", options: [.regularExpression, .caseInsensitive])
        return words(t) * 2 < words(seen)
    }

    /// HTML that shows nothing: no words and no pictures, as a mail sent with only a file often is.
    static func blank(_ h: String) -> Bool {
        let body = Outgoing.bodyOf(h)
        guard body.range(of: "<img", options: .caseInsensitive) == nil else { return false }
        return body.replacingOccurrences(of: "<[^>]*>|&nbsp;|&#160;", with: "", options: .regularExpression).allSatisfy(\.isWhitespace)
    }

    /// Plain text with links, and the quoted tail folded.
    static func text(_ s: String) -> String {
        // Runs of blank lines, common in text parts made from HTML, close up to one.
        let lines = s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n[ \t]*\n(?:[ \t]*\n)+", with: "\n\n", options: .regularExpression)
            .components(separatedBy: "\n")
        let cut = quoteStart(lines)
        let head = linked(lines[..<cut].joined(separator: "\n").trimmingCharacters(in: .newlines))
        guard cut < lines.count else { return head }
        return head + "<details class=q><summary>···</summary>\(linked(lines[cut...].joined(separator: "\n")))</details>"
    }

    /// Plain text split into line blocks so explicit newlines get 1.5-line spacing while soft wraps stay tight.
    static func renderedText(_ s: String) -> String {
        let lines = s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n[ \t]*\n(?:[ \t]*\n)+", with: "\n\n", options: .regularExpression)
            .components(separatedBy: "\n")
        let cut = quoteStart(lines)
        let bodyLines = lines[..<cut].joined(separator: "\n").trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        var out = ""
        var blank = false
        for line in bodyLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blank = true
                continue
            }
            let cls = blank && !out.isEmpty ? "ln b" : "ln"
            out += "<div class=\"\(cls)\">\(linked(line))</div>"
            blank = false
        }
        guard cut < lines.count else { return out }
        return out + "<details class=q><summary>···</summary>\(linked(lines[cut...].joined(separator: "\n")))</details>"
    }

    nonisolated(unsafe) private static let previews: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 2000
        return c
    }()

    /// One-line preview for a folded mail or wide inbox row, without the quoted tail Gmail leaves in its snippet.
    static func preview(_ l: Letter) -> String {
        let key = "\(l.id)/\(l.bulk)/\(l.text?.utf8.count ?? -1)/\(l.html?.utf8.count ?? -1)/\(l.snippet.utf8.count)" as NSString
        if let hit = previews.object(forKey: key) { return hit as String }
        let out: String
        if let t = l.text, !l.bulk, !stub(t, of: l.html) {
            let lines = t.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            let raw = lines[..<quoteStart(lines)]
                .joined(separator: " ")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            let clean = stripQuote(raw)
            out = clean.isEmpty ? stripQuote(l.snippet) : String(clean.prefix(200))
        } else {
            out = stripQuote(l.snippet)
        }
        previews.setObject(out as NSString, forKey: key)
        return out
    }

    /// Cuts trailing quote attribution ("On Mon, Dec 14, 2026 at 9:00 AM …", "Am 14. Dez. 2026 um 09:00 …",
    /// or a forwarded-message divider) out of a single-line snippet. Keeps the original when nothing sits before it.
    static func stripQuote(_ s: String) -> String {
        let patterns = [
            #"(?:^|\s)On\s+(?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),?\s+)?(?:[A-Z][a-z]{2,8}\.?\s+\d{1,2}|\d{1,2}\s+[A-Z][a-z]{2,8}\.?),?\s+\d{4},?\s+at\s+\d{1,2}:\d{2}"#,
            #"(?:^|\s)On\s+(?:\d{4}-\d{2}-\d{2}|\d{1,2}[./]\d{1,2}[./]\d{2,4})[\s,]+(?:at\s+)?\d{1,2}:\d{2}"#,
            #"(?:^|\s)Am\s+(?:[A-Z][a-z]{1,2}\.?,?\s+)?\d{1,2}\.\s*(?:[A-ZÄÖÜ][a-zäöüß]{2,8}\.?\s+|\d{1,2}\.)\d{2,4},?\s+um\s+\d{1,2}:\d{2}"#,
            #"(?:^|\s)(?:-{5,}\s*(?:Forwarded message|Original Message)\s*-{5,}|Begin forwarded message:)"#,
        ]
        var cut = s.endIndex
        for p in patterns {
            if let r = s.range(of: p, options: .regularExpression), r.lowerBound < cut { cut = r.lowerBound }
        }
        let head = s[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
        return head.isEmpty ? s : head
    }

    /// Where the trailing run of "> " lines starts, with the "On … wrote:" lines above it. `lines.count` when there is none.
    static func quoteStart(_ lines: [String]) -> Int {
        let blank = { (s: String) in s.allSatisfy(\.isWhitespace) }
        var i = lines.count
        while i > 0, blank(lines[i - 1]) || lines[i - 1].hasPrefix(">") { i -= 1 }
        guard lines[i...].contains(where: { $0.hasPrefix(">") }) else { return lines.count }
        var j = i
        while j > 0, blank(lines[j - 1]) { j -= 1 }
        // Mail clients wrap a long attribution over two lines.
        if j > 0, lines[j - 1].hasSuffix("wrote:") {
            j -= 1
            if j > 0, !lines[j].hasPrefix("On "), lines[j - 1].hasPrefix("On ") { j -= 1 }
            return j
        }
        return i
    }

    private static func linked(_ s: String) -> String {
        let ns = s as NSString
        var out = ""
        var at = 0
        for m in detector.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            guard let url = m.url, ["http", "https", "mailto"].contains(url.scheme ?? "") else { continue }
            out += e(ns.substring(with: NSRange(location: at, length: m.range.location - at)))
            out += "<a href=\"\(e(url.absoluteString))\">\(e(ns.substring(with: m.range)))</a>"
            at = NSMaxRange(m.range)
        }
        return out + e(ns.substring(from: at))
    }

    /// Separate To and Cc lines as HTML. The address after "you" is the one the sender used.
    private static func recipients(_ l: Letter, _ me: Set<String>) -> String {
        func names(_ h: String) -> String {
            addresses(h).map { a in
                me.contains(a.email.lowercased())
                    ? "you <span class=addr>\(e(a.email.lowercased()))</span>"
                    : e(a.name.isEmpty ? a.email : a.name)
            }.joined(separator: ", ")
        }
        let to = names(l.to), cc = names(l.cc)
        return [to.isEmpty ? "" : "<div class=meta>To \(to)</div>",
                cc.isEmpty ? "" : "<div class=meta>Cc \(cc)</div>"]
            .filter { !$0.isEmpty }.joined()
    }

    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func e(_ s: String) -> String { Outgoing.escape(s) }

    /// Run in Emailer's own script world after each load. Writes each HTML mail into its frame, folds its quotes,
    /// and fits the frame to it. WebKit leaves srcdoc frames empty here, so the mail goes in this way.
    static let finish = """
    for (const f of document.querySelectorAll('iframe')) {
      const d = f.contentDocument
      if (!d || f.dataset.done) continue
      f.dataset.done = 1
      d.open()
      d.write(f.dataset.mail)
      d.close()
      const st = d.createElement('style')
      st.textContent = 'details.q>summary{list-style:none;cursor:default;color:#62625E;font:15px -apple-system,sans-serif}details.q>summary::-webkit-details-marker{display:none}'
      d.head ? d.head.append(st) : d.documentElement.append(st)
      for (const q of d.querySelectorAll('.gmail_quote, blockquote[type=cite]')) {
        if (q.parentElement && q.parentElement.closest('.gmail_quote, blockquote[type=cite], details.q')) continue
        const w = d.createElement('details'), s = d.createElement('summary')
        w.className = 'q'
        s.textContent = '···'
        q.replaceWith(w)
        w.append(s, q)
      }
      const fit = () => { f.style.height = Math.ceil(Math.max(d.documentElement.getBoundingClientRect().height, d.body ? d.body.scrollHeight : 0)) + 'px' }
      new ResizeObserver(fit).observe(d.documentElement)
      fit()
    }
    document.querySelector('details.pick')?.scrollIntoView({block: 'start'})
    """

    static let expandAll = "document.querySelectorAll('details.m').forEach(d => d.open = true)"

    private static let css = """
    :root{color-scheme:light dark;--ink:#222220;--soft:#62625E;--body:#F3F3F1;--rule:#D9D8D3;--mark:rgba(79,179,240,.4)}
    @media (prefers-color-scheme:dark){:root{--ink:#DEDDD7;--soft:#A6A59E;--body:#2E2E2C;--rule:#4A4A47;--mark:rgba(58,158,234,.42)}}
    html{background:var(--body);scrollbar-width:none}
    body{margin:0;padding:8px \(Int(Theme.margin))px 64px;font:15px/25px "Akkurat",-apple-system,sans-serif;color:var(--ink);-webkit-font-smoothing:antialiased}
    .wrap{max-width:\(Int(Beside.content))px;margin:0 auto}
    details.m{margin:0 0 24px}
    details.m+details.m{border-top:1px solid var(--rule);padding-top:24px}
    details.pick>summary .from{background:var(--mark);border-radius:2px;margin:0 -5px;padding:0 5px}
    summary{list-style:none;cursor:default}
    summary::-webkit-details-marker{display:none}
    details.m>summary{display:flex;gap:12px;align-items:baseline}
    .from{flex:none}
    .snip{flex:1;min-width:0;color:var(--soft);font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    details[open]>summary .snip{visibility:hidden}
    .when{flex:none;color:var(--soft);font-size:12px}
    .head{margin-top:4px;padding-bottom:16px;border-bottom:1px solid var(--rule)}
    .meta{color:var(--soft);font-size:13px;line-height:21px}
    .addr{font-size:12px;opacity:.7;margin-left:2px}
    .none{color:var(--soft)}
    .text{font:15px/25px "Maple Mono",ui-monospace,Menlo,monospace;white-space:pre-wrap;overflow-wrap:anywhere;max-width:\(Int(Beside.plain))px;margin-top:20px}
    .text .ln+.ln{margin-top:12px}
    .text .ln+.ln.b{margin-top:25px}
    a{color:inherit}
    details.q{margin-top:14px}
    details.q>summary{color:var(--soft)}
    iframe{display:block;width:100%;height:0;border:0;margin-top:18px;background:#fff;border-radius:8px}
    """
}

/// Quiet section labels for the inbox: Today, Yesterday, This week, Earlier.
func dayGroup(_ d: Date, now: Date = Date()) -> String {
    let cal = Calendar.current
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
    if days <= 0 { return "Today" }
    if days == 1 { return "Yesterday" }
    if days < 7 { return "This week" }
    return "Earlier"
}

/// The time today, then Yesterday, the weekday this week, "Nov 28", and "Nov 2025" for older years.
func when(_ d: Date, now: Date = Date()) -> String {
    let cal = Calendar.current
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
    if days <= 0 { return clock(d) }
    if days == 1 { return "Yesterday" }
    if days < 7 { return d.formatted(.dateTime.weekday(.wide)) }
    if cal.isDate(d, equalTo: now, toGranularity: .year) { return d.formatted(.dateTime.month(.abbreviated).day()) }
    return d.formatted(.dateTime.month(.abbreviated).year())
}

/// A coming time: "11:00 AM" today, "Tomorrow 5:30 AM" past midnight.
func ahead(_ d: Date, now: Date = Date()) -> String {
    Calendar.current.isDate(d, inSameDayAs: now) ? clock(d) : "Tomorrow \(clock(d))"
}

/// The time of day in the Mac's own 12- or 24-hour form.
func clock(_ d: Date) -> String {
    d.formatted(date: .omitted, time: .shortened)
}
