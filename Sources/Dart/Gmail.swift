import AppKit
import CryptoKit
import Foundation
import Network
import Security

// Gmail over REST. OAuth for a desktop client with a loopback redirect and
// PKCE, then: list the inbox's threads, read a thread in full, change its labels,
// trash and untrash it, and send.

enum Fail: Error {
    /// The refresh token is gone or revoked. Sign in again.
    case auth
    case other(String)
}

enum Paths {
    static let dir: URL = {
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        let dir = config.appendingPathComponent("dart")
        // Telex's folder, from before the rename, moves over once. It fails harmlessly after that.
        try? FileManager.default.moveItem(at: config.appendingPathComponent("telex"), to: dir)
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

/// The OAuth client Google Cloud hands out as a JSON download.
struct OAuthClient: Sendable {
    let id: String
    let secret: String

    static func load() -> OAuthClient? {
        struct Keys: Decodable { let client_id: String; let client_secret: String }
        struct File: Decodable { let installed: Keys?; let web: Keys? }
        guard let data = try? Data(contentsOf: Paths.client),
              let file = try? JSONDecoder().decode(File.self, from: data),
              let keys = file.installed ?? file.web
        else { return nil }
        return OAuthClient(id: keys.client_id, secret: keys.client_secret)
    }
}

/// The refresh token, as a generic password.
enum Keychain {
    private static var query: [String: Any] { query("local.dart") }

    private static func query(_ service: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "gmail-refresh-token",
    ] }

    static func read() -> String? {
        if let token = read("local.dart") { return token }
        // Telex's sign-in, from before the rename, moves over once.
        guard let token = read("local.telex"), (try? write(token)) != nil else { return nil }
        SecItemDelete(query("local.telex") as CFDictionary)
        return token
    }

    private static func read(_ service: String) -> String? {
        var q = query(service)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Fail.other("Keychain error \(status)") }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

actor Gmail {
    private static let api = "https://gmail.googleapis.com/gmail/v1/users/me"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let scope = "https://www.googleapis.com/auth/gmail.modify"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private let client: OAuthClient
    private let refresh: String
    private var access: (token: String, until: Date)?
    private(set) var email = ""

    init(client: OAuthClient, refresh: String) {
        self.client = client
        self.refresh = refresh
    }

    /// The sign-in in the Keychain, if there is one. No network, so an offline start still reaches the schedule.
    static func stored(_ client: OAuthClient) -> Gmail? {
        Keychain.read().map { Gmail(client: client, refresh: $0) }
    }

    /// Run Google's consent screen in the browser and keep the refresh token.
    static func signIn(_ client: OAuthClient) async throws -> Gmail {
        let verifier = random(32)
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = random(16)
        let loopback = try Loopback()
        let (code, redirect) = try await loopback.code(state: state) { redirect in
            var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            url.queryItems = [
                .init(name: "client_id", value: client.id),
                .init(name: "redirect_uri", value: redirect),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: scope),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "state", value: state),
                .init(name: "access_type", value: "offline"),
                .init(name: "prompt", value: "consent"),
            ]
            NSWorkspace.shared.open(url.url!)
        }
        struct Grant: Decodable { let refresh_token: String? }
        let grant: Grant = try await post(tokenURL, [
            "code": code,
            "client_id": client.id,
            "client_secret": client.secret,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
        guard let refresh = grant.refresh_token else { throw Fail.other("Google sent no refresh token") }
        try Keychain.write(refresh)
        return Gmail(client: client, refresh: refresh)
    }

    /// The account's address, asked once.
    func me() async throws -> String {
        if email.isEmpty {
            struct Profile: Decodable { let emailAddress: String }
            let p: Profile = try await get("/profile", [])
            email = p.emailAddress
        }
        return email
    }

    /// The account and every address it sends as, lowercased, with the name each one sends under.
    func addresses() async throws -> [String: String] {
        struct Alias: Decodable { let sendAsEmail: String; let displayName: String? }
        struct List: Decodable { let sendAs: [Alias]? }
        let l: List = try await get("/settings/sendAs", [])
        var out = [try await me().lowercased(): ""]
        for a in l.sendAs ?? [] { out[a.sendAsEmail.lowercased()] = a.displayName ?? "" }
        return out
    }

    /// The inbox's threads, newest first, with the history id that changes whenever a thread does.
    /// A label's threads, newest first.
    /// The threads under a label, or those a Gmail search finds. Search leaves out spam and trash, as Gmail does.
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

    /// Label ids by lowercased name.
    func labels() async throws -> [String: String] {
        struct Label: Decodable { let id: String; let name: String }
        struct List: Decodable { let labels: [Label]? }
        let l: List = try await get("/labels", [])
        return Dictionary((l.labels ?? []).map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
    }

    /// Reads threads eight at a time. Gmail allows about 50 reads a second per user.
    func threads(_ ids: [String]) async throws -> [Conversation] {
        _ = try await token()
        var refs = ids.makeIterator()
        return try await withThrowingTaskGroup(of: Conversation?.self) { group in
            for _ in 0..<8 {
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
        // Reading many threads at once, as a search does, runs into Gmail's per-second limit. Wait and try again.
        for wait in [1.0, 2, 4, 8] {
            do {
                let t: Thread = try await get("/threads/\(id)", [.init(name: "format", value: "full")])
                return Conversation(id: t.id, history: t.historyId, messages: t.messages ?? [])
            } catch Status.code(404, _) {
                return nil
            } catch Status.busy(let after) {
                try await Task.sleep(for: .seconds(min(after ?? wait, 10)))
            }
        }
        throw Status.busy(nil)
    }

    /// Send a raw RFC 5322 message. A reply names its thread so Gmail files it there.
    /// Through Gmail's upload endpoint, which takes messages up to 35 MB where the plain call stops at 5.
    func send(_ raw: String, thread: String?) async throws {
        let b = "dart-upload-\(UUID().uuidString)"
        let meta = try JSONEncoder().encode(["threadId": thread])
        var body = Data("--\(b)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8) + meta
        body += Data("\r\n--\(b)\r\nContent-Type: message/rfc822\r\n\r\n\(raw)\r\n--\(b)--\r\n".utf8)
        var req = URLRequest(url: URL(string: "https://gmail.googleapis.com/upload/gmail/v1/users/me/messages/send?uploadType=multipart")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        do {
            _ = try await Self.send(req)
        } catch Status.code(401, let b) {
            access = nil
            throw Status.code(401, b)
        }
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

    private func token() async throws -> String {
        if let a = access, Date() < a.until { return a.token }
        struct Access: Decodable { let access_token: String; let expires_in: Double? }
        let a: Access
        do {
            a = try await Self.post(Self.tokenURL, [
                "client_id": client.id,
                "client_secret": client.secret,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
            ])
        } catch Status.code(let c, _) where c == 400 || c == 401 {
            // Google answers 400 invalid_grant when the token was revoked or expired.
            throw Fail.auth
        }
        access = (a.access_token, Date().addingTimeInterval((a.expires_in ?? 3600) - 60))
        return a.access_token
    }

    private func postJSON<T: Encodable>(_ path: String, _ body: T) async throws {
        var req = URLRequest(url: URL(string: Self.api + path)!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        do {
            _ = try await Self.send(req)
        } catch Status.code(401, let b) {
            access = nil
            throw Status.code(401, b)
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        var url = URLComponents(string: Self.api + path)!
        if !query.isEmpty { url.queryItems = query }
        var req = URLRequest(url: url.url!)
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        do {
            return try JSONDecoder().decode(T.self, from: try await Self.send(req))
        } catch Status.code(401, let body) {
            // An API 401 means a stale access token, not a lost sign-in. Fetch a fresh one next time.
            access = nil
            throw Status.code(401, body)
        }
    }

    // MARK: HTTP

    enum Status: Error {
        case code(Int, String)
        /// Rate limited. Retry after this many seconds when Gmail says.
        case busy(TimeInterval?)
    }

    private static func post<T: Decodable>(_ url: URL, _ form: [String: String]) async throws -> T {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form.map { "\(encode($0.key))=\(encode($0.value))" }.joined(separator: "&").utf8)
        return try JSONDecoder().decode(T.self, from: try await send(req))
    }

    private static func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let body = String(decoding: data, as: UTF8.self)
            // Gmail says 403 rateLimitExceeded or userRateLimitExceeded when a user reads too fast.
            if code == 429 || (code == 403 && body.range(of: "ratelimitexceeded", options: .caseInsensitive) != nil) {
                throw Status.busy(http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
            }
            throw Status.code(code, String(body.prefix(300)))
        }
        return data
    }
}

/// Waits on 127.0.0.1 for Google's redirect and hands back the code.
private final class Loopback: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dart.loopback")
    // Every handler runs on `queue`, so these need no lock.
    private var cont: CheckedContinuation<(String, String), Error>?
    private var redirect = ""

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    /// Calls `open` with the redirect URI once listening, then returns (code, redirect).
    func code(state: String, open: @escaping @Sendable (String) -> Void) async throws -> (String, String) {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                self.cont = cont
                self.listener.stateUpdateHandler = { [self] s in
                    switch s {
                    case .ready:
                        redirect = "http://127.0.0.1:\(listener.port!.rawValue)"
                        let r = redirect
                        DispatchQueue.main.async { open(r) }
                    case .failed(let e):
                        finish(.failure(Fail.other(e.localizedDescription)))
                    default:
                        break
                    }
                }
                self.listener.newConnectionHandler = { [self] conn in serve(conn, state: state) }
                self.listener.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 300) { self.finish(.failure(Fail.other("Sign-in timed out"))) }
            }
        }
    }

    private func serve(_ conn: NWConnection, state: String) {
        conn.start(queue: queue)
        // Browsers also open idle preconnect sockets and ask for /favicon.ico. Only the redirect carries our state.
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [self] data, _, _, _ in
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? ""
            let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let items = URLComponents(string: "http://x\(path)")?.queryItems ?? []
            let value = { (k: String) in items.first { $0.name == k }?.value }
            guard value("state") == state else {
                conn.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let code = value("code")
            let body = code != nil ? "Dart is signed in. You can close this tab." : "Sign-in was cancelled. Try again from Dart."
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
            finish(code.map { .success($0) } ?? .failure(Fail.other(value("error") ?? "Sign-in failed")))
        }
    }

    private func finish(_ r: Result<String, Error>) {
        guard let c = cont else { return }
        cont = nil
        listener.cancel()
        c.resume(with: r.map { ($0, redirect) })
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

private let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

/// Percent-encode everything outside RFC 3986's unreserved set.
func encode(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
}

private func random(_ bytes: Int) -> String {
    var buf = [UInt8](repeating: 0, count: bytes)
    precondition(SecRandomCopyBytes(kSecRandomDefault, bytes, &buf) == errSecSuccess)
    return base64url(Data(buf))
}

private func base64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
