import XCTest
@testable import Emailer

@MainActor
final class DraftTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appending(path: "emailer-test-\(UUID().uuidString)") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    func testADraftComesBackWithItsFilesAndQuote() throws {
        let store = DraftStore(dir: dir)
        let d = Draft()
        d.to = "Lena <lena@example.org>"
        d.body = "Hello"
        d.parent = .init(id: "m1", thread: "t1", messageID: "<m1@x>", references: "<m0@x>")
        d.quote = Quote(Letter(), forward: true)
        d.files = [Attachment(name: "theirs.pdf", type: "application/pdf", message: "m1", id: "a1"),
                   Attachment(name: "mine.pdf", type: "application/pdf", data: Data([1, 2]))]
        try store.save(d)
        let back = try XCTUnwrap(store.load().first)
        XCTAssertEqual(back.id, d.id)
        XCTAssertEqual([back.to, back.body, back.parent?.thread], [d.to, "Hello", "t1"])
        XCTAssertEqual(back.quote, d.quote)
        XCTAssertEqual(back.files, d.files)
        XCTAssertNil(back.error)
        store.remove(back)
        XCTAssertTrue(store.load().isEmpty)
    }

    /// A mail that was on its way when Emailer died may have gone out, so it must not look like a plain draft.
    func testAMailCaughtMidSendSaysSo() throws {
        let store = DraftStore(dir: dir)
        let d = Draft()
        d.body = "Hello"
        try store.save(d, sending: true)
        XCTAssertEqual(store.load().first?.error, DraftStore.unsure)
        try store.save(d)
        XCTAssertNil(store.load().first?.error)
    }

    func testAMissingFileIsNamedAndABrokenFolderIsSkipped() throws {
        let store = DraftStore(dir: dir)
        let d = Draft()
        d.files = [Attachment(name: "mine.pdf", type: "application/pdf", data: Data([1]))]
        try store.save(d)
        try FileManager.default.removeItem(at: dir.appending(path: d.id).appending(path: "file-0"))
        try FileManager.default.createDirectory(at: dir.appending(path: "broken"), withIntermediateDirectories: true)
        let all = store.load()
        XCTAssertEqual(all.count, 1)
        XCTAssertTrue(all[0].files.isEmpty)
        XCTAssertNotNil(all[0].error)
    }

    func testBlankDraftsArentKept() {
        let d = Draft()
        XCTAssertTrue(d.blank)
        d.subject = "Hi"
        XCTAssertFalse(d.blank)
        let reply = Draft()
        reply.parent = .init(id: "m", thread: "t", messageID: "", references: "")
        reply.to = "lena@example.org"
        reply.subject = "Re: Hi"
        XCTAssertTrue(reply.blank)
    }

    func testMailtoLinks() throws {
        let m = try XCTUnwrap(Mailto(URL(string: "mailto:a@b.co,c@d.co?subject=Hi%20there&cc=e@f.co&body=One%0D%0ATwo")!))
        XCTAssertEqual([m.to, m.cc, m.subject, m.body], ["a@b.co,c@d.co", "e@f.co", "Hi there", "One\nTwo"])
        // A line break in the subject can't start a header of its own.
        XCTAssertEqual(Mailto(URL(string: "mailto:a@b.co?subject=Hi%0ABcc:%20x@y.co")!)?.subject, "Hi Bcc: x@y.co")
        XCTAssertNil(Mailto(URL(string: "emailer://inbox")!))
    }

    func testUnsubscribePicksOneClickThenMailThenWeb() {
        let both = "<mailto:leave@list.co?subject=stop>, <https://list.co/u?id=1>"
        XCTAssertEqual(Unsubscribe(header: both, post: "List-Unsubscribe=One-Click"), .post(URL(string: "https://list.co/u?id=1")!))
        var mail = Mailto(URL(string: "mailto:leave@list.co")!)!
        mail.subject = "stop"
        XCTAssertEqual(Unsubscribe(header: both, post: ""), .mail(mail))
        XCTAssertEqual(Unsubscribe(header: "<https://list.co/u>", post: ""), .web(URL(string: "https://list.co/u")!))
        // One click needs https.
        XCTAssertEqual(Unsubscribe(header: "<http://list.co/u>", post: "List-Unsubscribe=One-Click"), .web(URL(string: "http://list.co/u")!))
        XCTAssertNil(Unsubscribe(header: "<file:///etc/passwd>", post: "List-Unsubscribe=One-Click"))
        XCTAssertNil(Unsubscribe(header: "", post: ""))
    }
}
