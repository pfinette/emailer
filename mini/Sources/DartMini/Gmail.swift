import AppKit
import CryptoKit
import Foundation
import Network
import Security

// Gmail over REST. OAuth for a desktop client with a loopback redirect and
// PKCE, then: list unread inbox mail and check it is still waiting.

enum Fail: Error {
    /// The refresh token is gone or revoked. Sign in again.
    case auth
    case other(String)
}

enum Paths {
    static let dir: URL = {
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        let dir = config.appendingPathComponent("dart-mini")
        // Darty's folder, from before the rename, moves over once. It fails harmlessly after that.
        try? FileManager.default.moveItem(at: config.appendingPathComponent("darty"), to: dir)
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
    private static var query: [String: Any] { query("local.dartmini") }

    private static func query(_ service: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "gmail-refresh-token",
    ] }

    static func read() -> String? {
        if let token = read("local.dartmini") { return token }
        // Darty's sign-in, from before the rename, moves over once.
        guard let token = read("local.darty"), (try? write(token)) != nil else { return nil }
        SecItemDelete(query("local.darty") as CFDictionary)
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

    /// Ids of unread inbox mail that arrived in [after, before), newest first.
    func unread(after: Date, before: Date) async throws -> [String] {
        struct Ref: Decodable { let id: String }
        struct List: Decodable { let messages: [Ref]? }
        // shortcut: one page of 100, enough for an hour of mail; page through if a round ever tops it.
        let q = "in:inbox is:unread after:\(Int(after.timeIntervalSince1970)) before:\(Int(before.timeIntervalSince1970))"
        let list: List = try await get("/messages", [.init(name: "q", value: q), .init(name: "maxResults", value: "100")])
        return (list.messages ?? []).map(\.id)
    }

    /// The ids still unread in the inbox. Mail read in Dart or Gmail drops out, and so does the dot.
    func stillUnread(_ ids: [String]) async throws -> Set<String> {
        _ = try await token()
        var refs = ids.makeIterator()
        return try await withThrowingTaskGroup(of: (String, Bool).self) { group in
            for _ in 0..<8 {
                guard let id = refs.next() else { break }
                group.addTask { (id, try await self.waiting(id)) }
            }
            var out = Set<String>()
            while let (id, live) = try await group.next() {
                if live { out.insert(id) }
                if let id = refs.next() { group.addTask { (id, try await self.waiting(id)) } }
            }
            return out
        }
    }

    private func waiting(_ id: String) async throws -> Bool {
        struct Labels: Decodable { let labelIds: [String]? }
        do {
            let m: Labels = try await get("/messages/\(id)", [.init(name: "format", value: "minimal")])
            let labels = Set(m.labelIds ?? [])
            return labels.contains("INBOX") && labels.contains("UNREAD")
        } catch Status.code(404, _) {
            // Deleted for good.
            return false
        }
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
    private let queue = DispatchQueue(label: "dartmini.loopback")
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
            let body = code != nil ? "Dart Mini is signed in. You can close this tab." : "Sign-in was cancelled. Try again from Dart Mini."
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
