import AppKit
import CryptoKit
import Foundation
import Network
import Security

// Gmail over REST, shared by Emailer and Emailer Mini. OAuth for a desktop client with a loopback
// redirect and PKCE, the refresh token in the Keychain, and authorized calls. Each app adds the
// Gmail calls it makes in an extension of `Gmail`.

public enum Fail: Error {
    /// The refresh token is gone or revoked. Sign in again.
    case auth
    case other(String)
}

/// The OAuth client Google Cloud hands out as a JSON download.
public struct OAuthClient: Sendable {
    let id: String
    let secret: String

    public static func load(_ file: URL) -> OAuthClient? {
        struct Keys: Decodable { let client_id: String; let client_secret: String }
        struct File: Decodable { let installed: Keys?; let web: Keys? }
        guard let data = try? Data(contentsOf: file),
              let file = try? JSONDecoder().decode(File.self, from: data),
              let keys = file.installed ?? file.web
        else { return nil }
        return OAuthClient(id: keys.client_id, secret: keys.client_secret)
    }
}

/// An app's refresh token, as a generic password under its own service name.
public struct Keychain: Sendable {
    let service: String
    /// The service name before the app's last rename. A sign-in found there moves over once.
    let old: String?

    public init(service: String, old: String? = nil) {
        self.service = service
        self.old = old
    }

    private static func query(_ service: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "gmail-refresh-token",
    ] }

    public func read() -> String? {
        if let token = Self.read(service) { return token }
        guard let old, let token = Self.read(old), (try? write(token)) != nil else { return nil }
        SecItemDelete(Self.query(old) as CFDictionary)
        return token
    }

    private static func read(_ service: String) -> String? {
        var q = query(service)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(Self.query(service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = Self.query(service)
            q[kSecValueData as String] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Fail.other("Keychain error \(status)") }
    }

    public func delete() {
        SecItemDelete(Self.query(service) as CFDictionary)
    }
}

public actor Gmail {
    private static let api = "https://gmail.googleapis.com/gmail/v1/users/me"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    /// Read, label, trash and send. Emailer's scope.
    public static let modify = "https://www.googleapis.com/auth/gmail.modify"
    /// Read only. Emailer Mini's scope, since it only lists mail.
    public static let readonly = "https://www.googleapis.com/auth/gmail.readonly"
    /// Tests swap in a session that never leaves the Mac.
    nonisolated(unsafe) static var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private let client: OAuthClient
    private let refresh: String
    private var access: (token: String, until: Date)?
    private var email = ""

    init(client: OAuthClient, refresh: String) {
        self.client = client
        self.refresh = refresh
    }

    /// The sign-in in the Keychain, if there is one. No network, so an offline start still works.
    public static func stored(_ client: OAuthClient, _ keychain: Keychain) -> Gmail? {
        keychain.read().map { Gmail(client: client, refresh: $0) }
    }

    /// Runs Google's consent screen in the browser and keeps the refresh token. `app` names the app on the page the browser lands on.
    /// `scope` is the access the app asks for, `modify` or `readonly`.
    public static func signIn(_ client: OAuthClient, _ keychain: Keychain, app: String, scope: String) async throws -> Gmail {
        let verifier = random(32)
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = random(16)
        let loopback = try Loopback()
        let (code, redirect) = try await loopback.code(state: state, app: app) { redirect in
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
        try keychain.write(refresh)
        return Gmail(client: client, refresh: refresh)
    }

    /// The account's address, asked once.
    public func me() async throws -> String {
        if email.isEmpty {
            struct Profile: Decodable { let emailAddress: String }
            let p: Profile = try await get("/profile", [])
            email = p.emailAddress
        }
        return email
    }

    /// A fresh access token. Read it before many calls at once, so they share one refresh.
    public func token() async throws -> String {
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

    /// A GET under users/me, decoded.
    public func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        var url = URLComponents(string: Self.api + path)!
        if !query.isEmpty {
            url.queryItems = query
            // URLComponents leaves + as is, and Google reads it as a space, so a search for c++ would lose it.
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return try JSONDecoder().decode(T.self, from: try await authed(URLRequest(url: url.url!)))
    }

    /// A JSON POST under users/me. The answer is dropped.
    public func postJSON<T: Encodable>(_ path: String, _ body: T) async throws {
        var req = URLRequest(url: URL(string: Self.api + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        _ = try await authed(req)
    }

    /// Sends with the access token. When Gmail says the account calls too fast, as during Emailer's reads at launch,
    /// it waits and tries again, so a file, an archive or a send doesn't fail on someone else's burst.
    public func authed(_ req: URLRequest) async throws -> Data {
        for wait in [1.0, 2, 4, 8] {
            do {
                return try await once(req)
            } catch Status.busy(let after) {
                try await Task.sleep(for: .seconds(min(after ?? wait, 10)))
            }
        }
        return try await once(req)
    }

    /// An API 401 means a stale access token, not a lost sign-in, so it fetches a fresh one and tries once more.
    private func once(_ req: URLRequest, fresh: Bool = false) async throws -> Data {
        var signed = req
        signed.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        do {
            return try await Self.send(signed)
        } catch Status.code(401, let body) {
            access = nil
            if fresh { throw Status.code(401, body) }
            return try await once(req, fresh: true)
        }
    }

    // MARK: HTTP

    public enum Status: Error {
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
    private let queue = DispatchQueue(label: "emailer.loopback")
    // Every handler runs on `queue`, so these need no lock.
    private var cont: CheckedContinuation<(String, String), Error>?
    private var redirect = ""

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    /// Calls `open` with the redirect URI once listening, then returns (code, redirect).
    func code(state: String, app: String, open: @escaping @Sendable (String) -> Void) async throws -> (String, String) {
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
                self.listener.newConnectionHandler = { [self] conn in serve(conn, state: state, app: app) }
                self.listener.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 300) { self.finish(.failure(Fail.other("Sign-in timed out"))) }
            }
        }
    }

    private func serve(_ conn: NWConnection, state: String, app: String) {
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
            let body = code != nil ? "\(app) is signed in. You can close this tab." : "Sign-in was cancelled. Try again from \(app)."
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
public func encode(_ s: String) -> String {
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
