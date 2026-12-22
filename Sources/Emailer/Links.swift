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
    case post(URL), mail(Mailto), web(URL)

    /// `header` is List-Unsubscribe, with each link in angle brackets. `post` is List-Unsubscribe-Post, which
    /// allows a one-click POST (RFC 8058).
    init?(header: String, post: String) {
        let urls = header.matches(of: /<([^>]*)>/).compactMap { URL(string: $0.output.1.filter { !$0.isWhitespace }) }
        let web = urls.first { $0.scheme?.lowercased() == "https" }
        if let web, post.lowercased().filter({ !$0.isWhitespace }).contains("list-unsubscribe=one-click") {
            self = .post(web)
        } else if let m = urls.lazy.compactMap(Mailto.init).first(where: { !addresses($0.to).allSatisfy(\.email.isEmpty) }) {
            self = .mail(m)
        } else if let web = web ?? urls.first(where: { $0.scheme?.lowercased() == "http" }) {
            self = .web(web)
        } else {
            return nil
        }
    }

    /// The one-click request. It carries no cookies and says nothing but the fixed form field.
    static func click(_ url: URL) async throws {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        let (_, resp) = try await URLSession(configuration: .ephemeral).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw URLError(.badServerResponse) }
    }
}
