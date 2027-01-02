import XCTest
import SwiftUI
import WebKit
@testable import GmailKit
@testable import Emailer

/// Stands in for Gmail: threads by label, an answer time, and whether a send is refused.
final class FakeGmail: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var threads: [String: [String]] = [:]
    nonisolated(unsafe) static var refuse = false
    nonisolated(unsafe) static var sent = 0
    nonisolated(unsafe) static var changes: [String] = []
    nonisolated(unsafe) static var listed: [String] = []
    nonisolated(unsafe) static var delay = 0.02

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!, path = url.path
        var code = 200
        var json = "{}"
        if url.host == "oauth2.googleapis.com" {
            json = #"{"access_token":"x","expires_in":3600}"#
        } else if path.hasSuffix("/profile") {
            json = #"{"emailAddress":"me@example.org"}"#
        } else if path.hasSuffix("/messages/send") {
            if Self.refuse { code = 400 } else { Self.sent += 1 }
        } else if path.hasSuffix("/labels") {
            json = #"{"labels":[{"id":"L1","name":"bulk"},{"id":"L2","name":"newsletter"},{"id":"L3","name":"spammy"},{"id":"L4","name":"rescued"}]}"#
        } else if path.hasSuffix("/threads") {
            let label = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "labelIds" }?.value ?? ""
            Self.listed.append(label)
            json = #"{"threads":[\#(Self.threads[label, default: []].map { #"{"id":"\#($0)","historyId":"1"}"# }.joined(separator: ","))]}"#
        } else if request.httpMethod == "POST" {
            Self.changes.append(url.lastPathComponent)
            if Self.refuse { code = 400 }
        } else if path.contains("/threads/") {
            let id = url.lastPathComponent
            json = Self.threads.values.contains { $0.contains(id) }
                ? #"{"id":"\#(id)","historyId":"1","messages":[{"id":"m\#(id)","threadId":"\#(id)","labelIds":["INBOX"],"internalDate":"1000","payload":{"headers":[{"name":"From","value":"Lena <lena@example.org>"}]}}]}"#
                : "{}"
            if json == "{}" { code = 404 }
        }
        let resp = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        let me = self
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay) { [json] in
            me.client?.urlProtocol(me, didReceive: resp, cacheStoragePolicy: .notAllowed)
            me.client?.urlProtocol(me, didLoad: Data(json.utf8))
            me.client?.urlProtocolDidFinishLoading(me)
        }
    }
}

@MainActor
final class DeskTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeGmail.self]
        Gmail.session = URLSession(configuration: c)
        FakeGmail.threads = [:]
        FakeGmail.refuse = false
        FakeGmail.sent = 0
        FakeGmail.changes = []
        FakeGmail.listed = []
        FakeGmail.delay = 0.02
        dir = FileManager.default.temporaryDirectory.appending(path: "emailer-test-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func desk() -> Desk {
        Desk(gmail: Gmail(client: OAuthClient(id: "x", secret: "x"), refresh: "x"), drafts: dir)
    }

    private func wait(_ what: String, _ ok: () -> Bool) async throws {
        for _ in 0..<400 where !ok() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(ok(), what)
    }

    /// Tab pressed before any other view was read must still pass the empty ones.
    func testThreadStaysVisibleWhenReplyMovesBesideIt() async throws {
        FakeGmail.threads = ["INBOX": ["reply-layout"]]
        let d = desk()
        d.uncover()
        try await wait("mail loaded") { d.current != nil && !d.email.isEmpty }
        d.open()
        Mailroom.warm()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Beside.window, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: RootView(d: d))
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        let web = Mailroom.web
        try await wait("reader attached") { web.window === window && web.frame.height > 100 }
        try await wait("message rendered") { !web.isLoading && web.url != nil }
        let splitLeft = Beside.window - Beside.replyWidth(in: Beside.window)
        d.startReply(all: false)
        try await wait("reply beside thread") { abs(web.frame.width - splitLeft) < 2 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(window.frame.width, Beside.window)
        XCTAssertTrue(web.window === window && !web.isHiddenOrHasHiddenAncestor)
        XCTAssertGreaterThan(web.visibleRect.height, 100)
        let text = try await web.evaluateJavaScript("document.body.innerText")
        XCTAssertTrue((text as? String)?.contains("Lena") == true)
        window.setContentSize(NSSize(width: 680, height: 700))
        try await wait("stacked reply") { web.frame.width == 680 && web.window === window }
        window.setContentSize(NSSize(width: Beside.window, height: 700))
        try await wait("side by side again") { abs(web.frame.width - splitLeft) < 2 && web.window === window }
        d.discard(try XCTUnwrap(d.reply))
        try await wait("back to centered reader") { web.frame.width == Beside.window && web.window === window }
    }

    func testTabWaitsForViewsNotReadYetAndSkipsEmptyOnes() async throws {
        FakeGmail.threads = ["INBOX": ["a1"], "L4": ["b2"]]
        FakeGmail.delay = 0.1
        let d = desk()
        var been: [Box] = []
        let c = d.$box.sink { been.append($0) }
        d.cycle(1)
        XCTAssertEqual(d.box, .inbox)
        try await wait("Tab lands on rescued") { d.box == .rescued }
        XCTAssertEqual(been, [.inbox, .rescued])
        c.cancel()
    }

    func testTabStaysInTheInboxWhenEverythingElseIsEmpty() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        let d = desk()
        var been: Set<Box> = []
        let c = d.$box.sink { been.insert($0) }
        d.cycle(1)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(been, [.inbox])
        c.cancel()
    }

    /// A view known to be empty is found again once mail comes in.
    func testTabFindsMailThatCameLater() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        let d = desk()
        d.cycle(1)
        try await Task.sleep(for: .milliseconds(800))
        FakeGmail.threads["L4"] = ["b2"]
        d.refresh()
        try await Task.sleep(for: .milliseconds(800))
        d.cycle(1)
        try await wait("Tab lands on rescued") { d.box == .rescued }
    }

    /// Bulk, newsletter and spammy change only with a delivery, so a refresh leaves them alone.
    func testARefreshReadsGatedViewsOnlyAfterADelivery() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        let d = desk()
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(Set(FakeGmail.listed), ["INBOX", "STARRED", "L1", "L2", "L3", "L4"])
        FakeGmail.listed = []
        d.refresh()
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(FakeGmail.listed.sorted(), ["INBOX", "L4", "STARRED"])
        FakeGmail.listed = []
        d.deliverNow()
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(FakeGmail.listed.sorted(), ["INBOX", "L1", "L2", "L3", "L4", "STARRED"])
    }

    func testAQuitWaitsForTheSendAndLeavesNoDraft() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        let d = desk()
        try await wait("the inbox is read") { d.loaded }
        FakeGmail.delay = 0.3
        let m = Draft()
        m.to = "lena@example.org"
        m.body = "Hi"
        d.send(m)
        XCTAssertTrue(d.busy)
        XCTAssertEqual(DraftStore(dir: dir).load().first?.error, DraftStore.unsure)
        let quit = await d.settle()
        XCTAssertTrue(quit)
        XCTAssertEqual(FakeGmail.sent, 1)
        XCTAssertTrue(DraftStore(dir: dir).load().isEmpty)
    }

    func testARefusedMailCallsTheQuitOffAndStaysOnDisk() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        FakeGmail.refuse = true
        let d = desk()
        try await wait("the inbox is read") { d.loaded }
        let m = Draft()
        m.to = "lena@example.org"
        m.body = "Hi"
        d.send(m)
        let quit = await d.settle()
        XCTAssertFalse(quit)
        XCTAssertEqual(d.compose?.body, "Hi")
        XCTAssertTrue(DraftStore(dir: dir).load().first?.error?.hasPrefix("Not sent") == true)
    }

    /// A reply left open comes back over its thread, even when that thread has left the inbox.
    func testAReplyComesBackOverItsThread() async throws {
        FakeGmail.threads = ["INBOX": ["a1"], "archived": ["c3"]]
        let r = Draft()
        r.parent = .init(id: "mc3", thread: "c3", messageID: "", references: "")
        r.body = "Half a tho"
        try DraftStore(dir: dir).save(r)
        let d = desk()
        try await wait("the reply is open") { d.mode == .reply }
        XCTAssertEqual(d.reply?.body, "Half a tho")
        XCTAssertEqual(d.current?.id, "c3")
    }

    /// When the thread is gone, the words still come back, as a new mail.
    func testAReplyToAThreadThatIsGoneBecomesANewMail() async throws {
        FakeGmail.threads = ["INBOX": ["a1"]]
        let r = Draft()
        r.parent = .init(id: "mdead", thread: "dead", messageID: "", references: "")
        r.body = "Half a tho"
        try DraftStore(dir: dir).save(r)
        let d = desk()
        try await wait("the words are open") { d.compose != nil }
        XCTAssertEqual(d.compose?.body, "Half a tho")
        XCTAssertNil(d.search)
    }
    func testImmediateUndoWaitsForTrash() async throws {
        FakeGmail.threads = ["INBOX": ["a"]]
        let d = desk()
        try await wait("inbox") { d.loaded }
        d.act(.trash)
        d.undo()
        _ = await d.settle()
        XCTAssertEqual(FakeGmail.changes, ["modify", "trash", "untrash", "modify"])
        XCTAssertEqual(d.current?.id, "a")
    }

    func testUndoMovePreservesInboxMembership() async throws {
        FakeGmail.threads = ["INBOX": ["a"], "STARRED": ["a"]]
        let d = desk()
        d.go(.starred)
        try await wait("starred") { d.loaded }
        d.act(.inbox)
        d.undo()
        _ = await d.settle()
        XCTAssertEqual(FakeGmail.changes, ["modify"])
        XCTAssertTrue(d.current?.letters.first?.labels.contains("INBOX") == true)
    }

    func testRefusalDoesNotInsertIntoAnotherView() async throws {
        FakeGmail.threads = ["INBOX": ["a"]]
        let d = desk()
        try await wait("inbox") { d.loaded }
        FakeGmail.refuse = true
        d.act(.archive)
        d.go(.starred)
        _ = await d.settle()
        XCTAssertTrue(d.rows.isEmpty)
        d.go(.inbox)
        d.undo()
        XCTAssertEqual(d.notice, "Nothing to undo")
    }

    func testAttachmentCannotBeOmittedByImmediateSend() async throws {
        let d = desk()
        try await wait("inbox") { d.loaded }
        d.newMail()
        let draft = try XCTUnwrap(d.compose)
        draft.to = "lena@example.org"
        let data = Data([1, 2, 3])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "example.txt")
        try data.write(to: file)
        XCTAssertThrowsError(try Desk.readAttachment(file, limit: 2))
        d.attach([file], to: draft)
        d.send(draft)
        XCTAssertTrue(d.compose === draft)
        try await wait("attached") { !d.attaching }
        XCTAssertEqual(draft.files.first?.data, data)
        XCTAssertEqual(FakeGmail.sent, 0)
    }
    func testOnlyLatestFiftyActionsRemainUndoable() async throws {
        FakeGmail.threads = ["INBOX": ["a"]]
        let d = desk()
        try await wait("inbox") { d.loaded }
        for _ in 0..<51 { d.act(.star) }
        for _ in 0..<50 { d.undo() }
        XCTAssertTrue(d.current?.starred == true)
        d.undo()
        XCTAssertEqual(d.notice, "Nothing to undo")
        _ = await d.settle()
        XCTAssertEqual(FakeGmail.changes.count, 101)
    }
}
