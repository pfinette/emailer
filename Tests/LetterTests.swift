import XCTest
@testable import Emailer

final class LetterTests: XCTestCase {
    func testAddressesSplitOutsideQuotesAndFlagJunk() {
        let a = addresses(#""Hoffmann, Lena" <lena@esade.edu>, Marc Schröder <marc@example.com>; ana@esade.edu, lena"#)
        XCTAssertEqual(a.map(\.email), ["lena@esade.edu", "marc@example.com", "ana@esade.edu", ""])
        XCTAssertEqual(a.map(\.name), ["Hoffmann, Lena", "Marc Schröder", "", "lena"])
    }

    func testReplyAllDropsMeTheNotMeListAndRepeats() {
        var l = Letter()
        l.from = "Lena <lena@esade.edu>"
        l.to = "Me <me@example.org>, Marc <marc@example.com>, hello@example.org"
        l.cc = "LENA@esade.edu, Ana <ana@esade.edu>"
        let r = replyAll(l, notMe: notMe(account: "Me@example.org", file: "# ours\nhello@example.org\n\n"))
        XCTAssertEqual(r.to.map(\.email), ["lena@esade.edu", "marc@example.com"])
        XCTAssertEqual(r.cc.map(\.email), ["ana@esade.edu"])
    }

    func testReplyAllPrefersReplyToAndMovesCcUpWhenToIsEmpty() {
        var l = Letter()
        l.from = "Newsletter <no-reply@example.net>"
        l.replyTo = "reader@example.com"
        XCTAssertEqual(replyAll(l, notMe: []).to.map(\.email), ["reader@example.com"])

        l = Letter()
        l.from = "me@example.org"
        l.cc = "ana@esade.edu"
        let r = replyAll(l, notMe: ["me@example.org"])
        XCTAssertEqual(r.to.map(\.email), ["ana@esade.edu"])
        XCTAssertTrue(r.cc.isEmpty)
    }

    func testLetterTakesFirstBodiesAndAttachmentsFromNestedParts() throws {
        func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
        // "Grüße" in ISO-8859-1
        let latin = Data([0x47, 0x72, 0xFC, 0xDF, 0x65]).base64EncodedString()
        let json = """
        {"id":"m1","threadId":"t1","labelIds":["INBOX","UNREAD"],"snippet":"Gr&#39;s &amp; more","internalDate":"1700000000000","payload":{
          "mimeType":"multipart/mixed","headers":[{"name":"From","value":"Lena <lena@esade.edu>"},{"name":"Message-Id","value":"<a@b>"}],
          "parts":[
            {"mimeType":"multipart/alternative","parts":[
              {"mimeType":"text/plain","headers":[{"name":"Content-Type","value":"text/plain; charset=\\"ISO-8859-1\\""}],"body":{"data":"\(latin)"}},
              {"mimeType":"text/html","body":{"data":"\(b64("<b>hi</b>"))"}}
            ]},
            {"mimeType":"application/pdf","filename":"agenda.pdf","body":{"attachmentId":"att1"}}
          ]}}
        """
        let l = Letter(try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8)))
        XCTAssertEqual(l.text, "Grüße")
        XCTAssertEqual(l.html, "<b>hi</b>")
        XCTAssertEqual(l.attachments, [Attachment(name: "agenda.pdf", type: "application/pdf", message: "m1", id: "att1")])
        XCTAssertEqual(l.messageID, "<a@b>")
        XCTAssertEqual(l.labels, ["INBOX", "UNREAD"])
        XCTAssertEqual(l.snippet, "Gr's & more")
    }

    func testSuggestMatchesWordStartsWithoutCaseOrAccents() {
        let people = [Person(name: "Marc Schröder", email: "marc@example.com"), Person(name: "Lena Hoffmann", email: "lena@esade.edu")]
        XCTAssertEqual(suggest(people, " schro").map(\.email), ["marc@example.com"])
        XCTAssertEqual(suggest(people, "esade").map(\.email), ["lena@esade.edu"])
        XCTAssertEqual(suggest(people, "arc"), [])
        XCTAssertEqual(suggest(people, "  "), [])
    }
}

extension LetterTests {
    func testInvalidReplyToNeverRedirectsReplyToTheTeam() {
        var l = Letter()
        l.from = "lena@example.org"
        l.to = "me@example.org, team@example.org"
        l.replyTo = "Lena"
        XCTAssertEqual(replyOne(l, notMe: ["me@example.org"]).map(\.email), ["lena@example.org"])
        l.from = ""
        XCTAssertTrue(replyOne(l, notMe: ["me@example.org"]).isEmpty)
    }
}
