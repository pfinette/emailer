import XCTest
@testable import Emailer

final class OutgoingTests: XCTestCase {
    let sig = Outgoing.signOff("Cheers,\r\nAna\n\nSent from Post\n\n \n")

    func testSignOffSitsExactlyOneEmptyLineUnderTheBody() {
        XCTAssertEqual(sig, ["Cheers,", "Ana", "", "Sent from Post"])
        XCTAssertEqual(Outgoing.signed("Hi Lena,\n\nYes.", sig), ["Hi Lena,", "", "Yes.", ""] + sig)
        XCTAssertEqual(Outgoing.signed("Yes.  \n\n\n \n", sig), ["Yes.", ""] + sig)
        XCTAssertEqual(Outgoing.signed(" \n", sig), sig)
    }

    func testNoSignatureFileMeansNoSignOff() {
        XCTAssertEqual(Outgoing.signOff(""), [])
        XCTAssertEqual(Outgoing.signOff(" \n\n"), [])
        XCTAssertEqual(Outgoing.signed("Yes.\n\n", []), ["Yes."])
    }

    func testHtmlHasListsMarksLinksAndNoStyling() {
        let html = Outgoing.html("**Thursday** works, *if* <you> agree:\n- one\n- [two](https://rdcl.is)\nDone", sig)
        XCTAssertTrue(html.hasPrefix("<div><b>Thursday</b> works, <i>if</i> &lt;you&gt; agree:</div><ul><li>one</li><li><a href=\"https://rdcl.is\">two</a></li></ul><div>Done</div><div><br></div>"))
        XCTAssertTrue(html.hasSuffix("<div>Ana</div><div><br></div><div>Sent from Post</div>"))
        XCTAssertFalse(html.contains("style"))
        XCTAssertFalse(html.contains("font"))
    }

    func testHeaderWordsEncodeOnlyWhatNeedsIt() {
        XCTAssertEqual(Outgoing.word("Re: dates"), "Re: dates")
        XCTAssertEqual(Outgoing.word("Grüße"), "=?UTF-8?B?R3LDvMOfZQ==?=")
        XCTAssertEqual(Outgoing.word("a\r\nBcc: x@y.z"), "a  Bcc: x@y.z")
        let long = Outgoing.word(String(repeating: "ü", count: 40))
        XCTAssertEqual(long.components(separatedBy: "\r\n ").count, 2)
        XCTAssertEqual(Outgoing.address(Address(name: "Hoffmann, \"Lena\"", email: "l@e.du")), #""Hoffmann, \"Lena\"" <l@e.du>"#)
    }

    func testMimeThreadsTheReplyAndCarriesBothParts() {
        let raw = Outgoing.mime(to: [Address(name: "Marc Schröder", email: "marc@example.com")], cc: [], subject: "Re: Vorwort",
                                body: "Ja.", signOff: sig, inReplyTo: "<b@x>", references: "<a@x>", boundary: "B")
        XCTAssertTrue(raw.hasPrefix("To: =?UTF-8?B?TWFyYyBTY2hyw7ZkZXI=?= <marc@example.com>\r\nSubject: Re: Vorwort\r\nIn-Reply-To: <b@x>\r\nReferences: <a@x> <b@x>\r\n"))
        XCTAssertFalse(raw.contains("From:"))
        XCTAssertFalse(raw.contains("Cc:"))
        XCTAssertTrue(raw.contains("Content-Type: text/plain; charset=UTF-8"))
        XCTAssertTrue(raw.contains("Content-Type: text/html; charset=UTF-8"))
        XCTAssertTrue(raw.hasSuffix("--B--\r\n"))
    }

    func testMarksWrapTheSelectionOrSitAtTheCaret() {
        XCTAssertEqual(Mark.bold.apply("say hi now", 4, 6).text, "say **hi** now")
        XCTAssertEqual(Mark.bold.apply("say hi now", 4, 6).lo, 6)
        XCTAssertEqual(Mark.italic.apply("ab", 1, 1).text, "a**b")
        XCTAssertEqual(Mark.italic.apply("ab", 1, 1).lo, 2)
        let link = Mark.link.apply("see docs", 4, 8)
        XCTAssertEqual(link.text, "see [docs]()")
        XCTAssertEqual(link.lo, 11)
        XCTAssertEqual(link.hi, 11)
    }

    func testFooterSitsUnderTheSignOffAboveTheQuote() {
        let footer = ["Pascal Finette, CEO of [radical](https://rdcl.is/)", "[Read the radical Briefing](https://briefing.rdcl.is/)"]
        let plain = Outgoing.plain("Hi", ["P"], footer: footer)
        XCTAssertEqual(plain, "Hi\r\n\r\nP\r\n\r\n-- \r\nPascal Finette, CEO of radical <https://rdcl.is/>\r\nRead the radical Briefing <https://briefing.rdcl.is/>\r\n")
        let html = Outgoing.footerHTML(footer)
        XCTAssertTrue(html.contains(#"<a style="color:#6b6b76" href="https://rdcl.is/">radical</a>"#))
        XCTAssertTrue(html.hasPrefix(#"<div><br></div><div class="gmail_signature""#))
        XCTAssertEqual(Outgoing.footerHTML([]), "")
    }
}
