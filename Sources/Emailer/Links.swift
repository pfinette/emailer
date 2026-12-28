import Foundation

// Links that become mail: mailto: addresses, and a list's own way out from its List-Unsubscribe header.

/// The parts of a mailto: link.
struct Mailto: Equatable {
    var to = "", cc = "", bcc = "", subject = "", body = ""

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "mailto", let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let line = { (s: String) in s.components(separatedBy: .newlines).joined(separator: " ") }
        to = line(c.path)
        for q in c.queryItems ?? [] {
            let v = q.value ?? ""
            switch q.name.lowercased() {
            case "to": to += (to.isEmpty ? "" : ", ") + line(v)
            case "cc": cc = line(v)
            case "bcc": bcc = line(v)
            case "subject": subject = line(v)
            case "body": body = v.replacingOccurrences(of: "\r\n", with: "\n")
            default: break
            }
        }
    }
}

/// How to leave a mailing list. One click comes first, then a mail, then the list's web page.
enum Unsubscribe: Equatable {
    case mail(Mailto), web(URL)

    // Gmail's parsed headers don't establish DKIM coverage. Let the user review the request.

    init?(header: String) {
        let urls = header.matches(of: /<([^>]*)>/).compactMap { URL(string: $0.output.1.filter { !$0.isWhitespace }) }
        if var m = urls.lazy.compactMap(Mailto.init).first(where: { !addresses($0.to).allSatisfy(\.email.isEmpty) }) {
            m.cc = ""
            m.bcc = ""
            if m.subject.isEmpty { m.subject = "unsubscribe" }
            if m.body.isEmpty { m.body = "unsubscribe" }
            self = .mail(m)
        } else if let web = urls.first(where: { $0.scheme?.lowercased() == "https" && $0.host != nil }) {
            self = .web(web)
        } else {
            return nil
        }
    }
}
