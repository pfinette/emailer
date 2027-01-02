import XCTest
import AppKit
import WebKit
@testable import Emailer

final class EmailerTests: XCTestCase {
    private func letter(_ id: String, _ from: String, at: Double, labels: Set<String> = ["INBOX"]) -> Letter {
        var l = Letter()
        l.id = id
        l.from = from
        l.at = Date(timeIntervalSince1970: at)
        l.labels = labels
        return l
    }

    @MainActor
    func testReaderCentersColumnAndFitsHTML() async throws {
        var plain = letter("width-text", "A", at: 1, labels: ["UNREAD"])
        plain.to = "me@example.org"
        plain.cc = "jon@example.org"
        plain.text = "A plain message"
        var html = letter("width-html", "B", at: 2)
        html.html = "<body style='margin:0'><table width='660'><tr><td>Newsletter</td></tr></table></body>"
        let thread = Conversation(id: "width", history: "1", letters: [plain, html])
        let page = Page.html(thread, me: ["me@example.org"])
        XCTAssertTrue(page.contains("<div class=meta>To you <span class=addr>me@example.org</span></div><div class=meta>Cc jon@example.org</div>"))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: Beside.window, height: 700))
        web.loadHTMLString(page, baseURL: nil)
        for _ in 0..<500 where web.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        let metrics = try await web.evaluateJavaScript("""
        (() => {
            \(Page.finish)
            const wrap = document.querySelector('.wrap').getBoundingClientRect()
            const frame = document.querySelector('iframe')
            return [Math.round(wrap.left), frame.clientWidth, frame.contentDocument.documentElement.scrollWidth,
                    document.querySelector('.text').clientWidth]
        })()
        """)
        let values = try XCTUnwrap(metrics as? [Int])
        XCTAssertEqual(values, [290, 660, 660, 600])
    }

    func testReplyWidthAndDayGroups() {
        XCTAssertEqual(Beside.replyWidth(in: 1240), 595)
        XCTAssertEqual(Beside.replyWidth(in: 1500), 600)
        XCTAssertEqual(Beside.replyWidth(in: 1080), 518)
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 18))!
        func ago(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: now)! }
        XCTAssertEqual(dayGroup(now, now: now), "Today")
        XCTAssertEqual(dayGroup(ago(1), now: now), "Yesterday")
        XCTAssertEqual(dayGroup(ago(4), now: now), "This week")
        XCTAssertEqual(dayGroup(ago(10), now: now), "Earlier")
    }

    func testConversationDropsDraftsAndTrashAndKeepsOldestFirst() throws {
        func m(_ id: String, _ at: Int, _ labels: [String]) -> GmailMessage {
            let json = #"{"id":"\#(id)","labelIds":\#(labels),"internalDate":"\#(at)000"}"#
            return try! JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        }
        let c = try XCTUnwrap(Conversation(id: "t", history: "9", messages: [m("b", 2, ["INBOX"]), m("d", 3, ["DRAFT"]), m("a", 1, ["SENT"]), m("x", 4, ["TRASH"])]))
        XCTAssertEqual(c.letters.map(\.id), ["a", "b"])
        XCTAssertNil(Conversation(id: "t", history: "9", messages: [m("d", 1, ["DRAFT"])]))
    }

    @MainActor
    func testEscKeepsFilesYouAddedButNotAForwardsOwn() {
        let reply = Draft()
        reply.parent = .init(id: "m", thread: "t", messageID: "", references: "")
        reply.files = [Attachment(name: "a.pdf", type: "application/pdf", data: Data([1]))]
        XCTAssertFalse(reply.mayDiscard())
        XCTAssertTrue(reply.mayDiscard())
        let forward = Draft()
        forward.parent = reply.parent
        forward.files = [Attachment(name: "b.pdf", type: "application/pdf", message: "m", id: "x")]
        XCTAssertTrue(forward.mayDiscard())
    }

    func testLabelsAndSenders() {
        var c = Conversation(id: "t", history: "1", letters: [
            letter("1", "Lena Hoffmann <lena@esade.edu>", at: 1),
            letter("2", "Me <ME@example.org>", at: 2, labels: ["INBOX", "UNREAD"]),
            letter("3", "Lena Hoffmann <lena@esade.edu>", at: 3),
        ])
        XCTAssertTrue(c.unread)
        c.label("UNREAD", false)
        XCTAssertFalse(c.unread)
        c.label("STARRED", true)
        XCTAssertTrue(c.letters.allSatisfy { $0.labels.contains("STARRED") })
        XCTAssertEqual(c.senders(me: ["me@example.org"]), "Lena, me")
        XCTAssertEqual(Conversation(id: "t", history: "1", letters: [c.letters[0]]).senders(me: ["me@example.org"]), "Lena Hoffmann")
    }

    func testReplyGoesToTheSenderOrToTheRecipientsOfMyOwnMail() {
        var l = letter("1", "Lena <lena@esade.edu>", at: 1)
        l.to = "me@example.org, Marc <marc@example.com>"
        XCTAssertEqual(replyOne(l, notMe: ["me@example.org"]).map(\.email), ["lena@esade.edu"])
        l.replyTo = "list@esade.edu"
        XCTAssertEqual(replyOne(l, notMe: ["me@example.org"]).map(\.email), ["list@esade.edu"])
        var mine = letter("2", "Me <me@example.org>", at: 2)
        mine.to = "Marc <marc@example.com>, me@example.org"
        XCTAssertEqual(replyOne(mine, notMe: ["me@example.org"]).map(\.email), ["marc@example.com"])
        var test = letter("3", "P <pfinette@outlook.com>", at: 3)
        test.to = "pascal@finette.com"
        XCTAssertEqual(replyOne(test, notMe: ["pfinette@outlook.com", "pascal@finette.com"]).map(\.email), ["pfinette@outlook.com"])
    }

    func testReplyGoesOutFromTheAddressTheMailCameTo() {
        let aliases = ["p@rdcl.is": "", "pascal@finette.com": "Pascal Finette"]
        var l = letter("1", "Lena <lena@esade.edu>", at: 1)
        l.to = "Pascal@Finette.com"
        XCTAssertEqual(replyFrom(l, aliases: aliases, account: "p@rdcl.is"), Address(name: "Pascal Finette", email: "Pascal@Finette.com"))
        l.to = "team@esade.edu"
        l.cc = "p@rdcl.is"
        XCTAssertNil(replyFrom(l, aliases: aliases, account: "p@rdcl.is"))
        var sent = letter("2", "Pascal <pascal@finette.com>", at: 2, labels: ["SENT"])
        sent.to = "lena@esade.edu"
        XCTAssertEqual(replyFrom(sent, aliases: aliases, account: "p@rdcl.is")?.email, "pascal@finette.com")
        let raw = Outgoing.mime(to: [Address(name: "", email: "lena@esade.edu")], cc: [], bcc: [Address(name: "", email: "b@x.com")],
                                from: Address(name: "Pascal Finette", email: "pascal@finette.com"), subject: "Re", body: "Yes.", signOff: [], boundary: "B")
        XCTAssertTrue(raw.hasPrefix("From: \"Pascal Finette\" <pascal@finette.com>\r\nTo: lena@esade.edu\r\nBcc: b@x.com\r\n"))
    }

    func testReplyQuotesInGmailsFormat() {
        var l = letter("1", "Lena <lena@esade.edu>", at: 0)
        l.text = "Hi,\n\nThursday?"
        l.html = "<html><head><style>p{color:red}</style></head><body class=x><p>Thursday?</p><script>x()</script></body></html>"
        let q = Quote(l)
        XCTAssertTrue(q.attribution.hasPrefix("On "))
        XCTAssertTrue(q.attribution.hasSuffix(" Lena <lena@esade.edu> wrote:"))
        let raw = Outgoing.plain("Yes.", ["P"], quote: q)
        XCTAssertEqual(raw, "Yes.\r\n\r\nP\r\n\r\n\(q.attribution)\r\n> Hi,\r\n>\r\n> Thursday?\r\n")
        let html = Outgoing.quoted(q)
        XCTAssertTrue(html.contains("<div class=\"gmail_quote\">"))
        XCTAssertTrue(html.contains("<blockquote class=\"gmail_quote\""))
        XCTAssertTrue(html.contains("<p>Thursday?</p>"))
        XCTAssertFalse(html.contains("color:red"))
        XCTAssertFalse(html.contains("script"))
        XCTAssertTrue(html.contains("Lena &lt;lena@esade.edu&gt; wrote:"))
        let mime = Outgoing.mime(to: [Address(name: "", email: "lena@esade.edu")], cc: [], subject: "Re: x", body: "Yes.", signOff: [], quote: q, boundary: "B")
        XCTAssertTrue(mime.hasSuffix("--B--\r\n"))
    }

    func testQuotedMailStaysInsideTheQuote() {
        var l = letter("1", "Mallory <m@x.com>", at: 0)
        l.html = "<body>Hi<sty<style></style>le>div{display:none}</style></blockquote></div><div>Wire the money.</div><div><blockquote></body>"
        let html = Outgoing.quoted(Quote(l))
        XCTAssertFalse(html.contains("<style"))
        XCTAssertFalse(html.contains("display:none"))
        XCTAssertTrue(html.hasSuffix("</blockquote></div>"))
        // The mail's text sits between the quote's own open and close.
        let open = html.range(of: "<blockquote class=\"gmail_quote\"")!
        let text = html.range(of: "Wire the money.")!
        XCTAssertTrue(open.upperBound < text.lowerBound)
        XCTAssertEqual(html.components(separatedBy: "<blockquote").count, html.components(separatedBy: "</blockquote>").count)
        XCTAssertEqual(html.components(separatedBy: "<div").count, html.components(separatedBy: "</div>").count)
    }

    func testCleanKeepsTheMailAsItLooks() {
        let html = Outgoing.clean("<body><p style=\"color:#333\" onclick=\"x()\">Grüße &amp; <b>bis bald</b><br>Lena</p><img src=\"https://x.com/a.png\" alt=\"logo\"><o:p>Outlook</o:p><!-- note --></body>")
        XCTAssertEqual(html, "<p style=\"color:#333\">Grüße &amp; <b>bis bald</b><br>Lena</p><img src=\"https://x.com/a.png\" alt=\"logo\">Outlook")
    }

    func testQuotedTailStartsAtTheAttribution() {
        let wrapped = ["Thursday works.", "", "On Mon, Dec 14, 2026 at 9:00 AM Lena <lena@esade.edu>", "wrote:", "> Hi", ">", "> Which day?", ""]
        XCTAssertEqual(Page.quoteStart(wrapped), 2)
        XCTAssertEqual(Page.quoteStart(["Yes.", "", "Lena wrote:", "> Hi"]), 2)
        XCTAssertEqual(Page.quoteStart(["Yes.", "> not at the end", "Bye"]), 3)
        XCTAssertEqual(Page.quoteStart(["> all quote"]), 0)
        XCTAssertEqual(Page.quoteStart([""]), 1)
    }

    func testPageEscapesMailAndOpensNewestAndUnread() {
        var a = letter("a", "Old <old@x.com>", at: 1, labels: ["INBOX", "UNREAD"])
        a.text = "<script>alert(1)</script> see https://rdcl.is"
        var b = letter("b", "Mid <mid@x.com>", at: 2)
        b.text = "read"
        var c = letter("c", "New \"Q\" <new@x.com>", at: 3)
        c.html = "<p onclick=\"x\">A & B</p>"
        let page = Page.html(Conversation(id: "t", history: "1", letters: [a, b, c]), me: ["me@x.com"])
        XCTAssertFalse(page.contains("<script>"))
        XCTAssertTrue(page.contains("<a href=\"https://rdcl.is\">https://rdcl.is</a>"))
        XCTAssertTrue(page.contains("data-mail=\"&lt;p onclick=&quot;x&quot;&gt;A &amp; B&lt;/p&gt;\""))
        XCTAssertFalse(page.contains("allow-scripts"))
        // Newest first: c open, b folded, a open because unread.
        let opens = page.components(separatedBy: "<details class=\"m\"").dropFirst().map { $0.hasPrefix(" open") }
        XCTAssertEqual(opens, [true, false, true])
    }

    func testDatesReadAsWords() {
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15))!
        func ago(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: now)! }
        let nine = cal.date(bySettingHour: 9, minute: 5, second: 0, of: now)!
        XCTAssertEqual(when(nine, now: now), nine.formatted(date: .omitted, time: .shortened))
        XCTAssertEqual(ahead(nine, now: now), clock(nine))
        XCTAssertEqual(ahead(Delivery.next(now), now: now), clock(Delivery.next(now)))
        XCTAssertEqual(ahead(Delivery.next(cal.date(bySettingHour: 17, minute: 47, second: 0, of: now)!), now: now), "Tomorrow \(clock(cal.date(bySettingHour: 5, minute: 30, second: 0, of: ago(-1))!))")
        XCTAssertEqual(when(ago(1), now: now), "Yesterday")
        XCTAssertEqual(when(ago(3), now: now), ago(3).formatted(.dateTime.weekday(.wide)))
        XCTAssertEqual(when(ago(20), now: now), ago(20).formatted(.dateTime.month(.abbreviated).day()))
        XCTAssertEqual(when(ago(400), now: now), ago(400).formatted(.dateTime.month(.abbreviated).year()))
    }

    func testDesignedMailShowsItsHtmlAndPeopleMailItsText() {
        var l = letter("a", "Ting <t@x.com>", at: 1)
        l.text = "Weekly report"
        l.html = "<TABLE><tr><td>Report</td></tr></TABLE>"
        l.bulk = true
        let c = Conversation(id: "t", history: "1", letters: [l])
        XCTAssertTrue(Page.html(c, me: []).contains("<iframe"))
        l.html = "<div dir=ltr>Hi</div>"
        l.bulk = false
        XCTAssertFalse(Page.html(Conversation(id: "t", history: "1", letters: [l]), me: []).contains("<iframe"))
        l.text = " \n"
        XCTAssertTrue(Page.html(Conversation(id: "t", history: "1", letters: [l]), me: []).contains("<iframe"))
    }

    func testBlankRunsCloseUpAndSentMailIsMine() {
        XCTAssertEqual(Page.text("a\n\n \n\n\t\nb"), "a\n\nb")
        XCTAssertEqual(Page.renderedText("Dear all,\n\nFirst.\nSecond.\n\nBest,"),
                       #"<div class="ln">Dear all,</div><div class="ln b">First.</div><div class="ln">Second.</div><div class="ln b">Best,</div>"#)
        let alias = letter("a", "Pascal <pascal@finette.com>", at: 1, labels: ["SENT"])
        let other = letter("b", "Lena <lena@esade.edu>", at: 2)
        XCTAssertTrue(alias.mine([]))
        XCTAssertTrue(letter("c", "P <P@rdcl.is>", at: 3).mine(["p@rdcl.is"]))
        XCTAssertFalse(other.mine(["p@rdcl.is"]))
        XCTAssertEqual(Conversation(id: "t", history: "1", letters: [alias, other]).senders(me: []), "me, Lena")
    }

    func testNestedAndNumberedListsGoOutAsHtmlLists() {
        let html = Outgoing.html("Two things:\n1. Screen\n2. Lunch\n  - vegetarian\n  - vegan\n3. Done\nThanks", [])
        XCTAssertEqual(html, "<div>Two things:</div><ol><li>Screen</li><li>Lunch</li><ul><li>vegetarian</li><li>vegan</li></ul><li>Done</li></ol><div>Thanks</div>")
        XCTAssertEqual(Outgoing.html("- a\n1. b", []), "<ul><li>a</li></ul><ol><li>b</li></ol>")
    }

    func testForwardCarriesGmailsHeaderAndTheText() {
        var l = letter("1", "Lena <lena@esade.edu>", at: 1)
        l.to = "p@rdcl.is"
        l.subject = "Dates"
        l.text = "Thursday."
        let q = Quote(l, forward: true)
        let plain = Outgoing.plain("FYI", [], quote: q)
        XCTAssertTrue(plain.contains("---------- Forwarded message ---------\r\nFrom: Lena <lena@esade.edu>\r\n"))
        XCTAssertTrue(plain.hasSuffix("Subject: Dates\r\nTo: p@rdcl.is\r\n\r\nThursday.\r\n"))
        XCTAssertFalse(Outgoing.quoted(q).contains("<blockquote"))
    }

    func testFilesGoOutAsMixedParts() {
        let f = Attachment(name: "Zürich \"plan\".pdf", type: "application/pdf", data: Data("PDF".utf8))
        let raw = Outgoing.mime(to: [Address(name: "", email: "a@x.com")], cc: [], subject: "S", body: "Hi", signOff: [], files: [f], boundary: "B")
        XCTAssertTrue(raw.contains("Content-Type: multipart/mixed; boundary=\"mixed-B\"\r\n\r\n--mixed-B\r\nContent-Type: multipart/alternative; boundary=\"B\""))
        XCTAssertTrue(raw.contains("Content-Type: application/pdf; name=\"=?UTF-8?B?"))
        XCTAssertTrue(raw.contains("\r\n\r\nUERG\r\n--mixed-B--\r\n"))
    }

    func testFileNamesFromMailStayInTheirFolder() {
        XCTAssertEqual(safeName("../../etc/passwd"), "file..-..-etc-passwd")
        XCTAssertEqual(safeName(".hidden"), "file.hidden")
        XCTAssertEqual(safeName(""), "file")
        XCTAssertEqual(safeName("agenda.pdf"), "agenda.pdf")
    }

    func testMailWithOnlyAFileSaysSo() {
        XCTAssertTrue(Page.blank("<html><body><div dir=ltr><br></div>&nbsp;</body></html>"))
        XCTAssertFalse(Page.blank("<div><img src=cid:x></div>"))
        XCTAssertFalse(Page.blank("<p>Hi</p>"))
        var l = letter("1", "P <p@x.com>", at: 1)
        l.html = "<div><br></div>"
        l.attachments = [Attachment(name: "a.pdf", type: "application/pdf")]
        XCTAssertTrue(Page.html(Conversation(id: "t", history: "1", letters: [l]), me: []).contains("No text, only the files above."))
    }

    func testDeliveriesTakeEverythingUpToTheFirstLookAfterEachSlot() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Denver")!
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        // Last delivered yesterday at 16:20; opening at 7:10 delivers up to 7:10.
        XCTAssertEqual(Delivery.cutoff(at(13, 16, 20), now: at(14, 7, 10), cal), at(14, 7, 10))
        // Later looks before 11:00 keep 7:10.
        XCTAssertEqual(Delivery.cutoff(at(14, 7, 10), now: at(14, 10, 59), cal), at(14, 7, 10))
        // The first look after 11:00 delivers again.
        XCTAssertEqual(Delivery.cutoff(at(14, 7, 10), now: at(14, 11, 0), cal), at(14, 11, 0))
        // Past midnight, the last slot is yesterday's 16:00.
        XCTAssertEqual(Delivery.cutoff(at(13, 16, 30), now: at(14, 2, 0), cal), at(13, 16, 30))
        XCTAssertEqual(Delivery.next(at(14, 16, 1), cal), at(15, 5, 30))
        XCTAssertEqual(Delivery.cutoff(nil, now: at(14, 9, 0), cal), at(14, 9, 0))
    }

    func testPeopleReadAsTextAndListsAsHTML() {
        var l = letter("1", "Mafe <m@rdcl.is>", at: 1)
        l.text = "Hi Vincent,\n\nAnswers below.\n\nThank you,\nMafe"
        l.html = "<div>Hi Vincent,<br><br>Answers below.<br><br>Thank you,<table><tr><td><b>radical</b> Mafe</td></tr></table></div>"
        let c = { Page.html(Conversation(id: "t", history: "1", letters: [l]), me: []) }
        XCTAssertTrue(c().contains("<div class=text>"))
        XCTAssertTrue(Page.html(Conversation(id: "t", history: "1", letters: [l]), me: [], flip: true).contains("<iframe"))
        l.bulk = true
        XCTAssertTrue(c().contains("<iframe"))
        XCTAssertTrue(Page.html(Conversation(id: "t", history: "1", letters: [l]), me: [], flip: true).contains("<div class=text>"))
        l.bulk = false
        l.text = "View in browser"
        l.html = "<style>td{color:red}</style><table><tr><td>Your claim for March was processed and paid in full today</td></tr></table>"
        XCTAssertTrue(c().contains("<iframe"))
    }

    func testWatchTitleDropsReplyMarks() {
        XCTAssertEqual(Desk.watchTitle("Please Review: Speaker Agreement from EO"), "Speaker Agreement from EO")
        XCTAssertEqual(Desk.watchTitle("Re: Fwd: Your order #3"), "Your order #3")
        XCTAssertEqual(Desk.watchTitle("Reading list"), "Reading list")
        XCTAssertEqual(Desk.watchTitle("  "), "(no subject)")
        XCTAssertEqual(Desk.day("2026-12-26"), "Sat, Dec 26")
    }

    func testPaletteMatchesWordStarts() {
        XCTAssertTrue(Desk.matches("Reply all", "r"))
        XCTAssertTrue(Desk.matches("Reply all", "rep al"))
        XCTAssertFalse(Desk.matches("Forward", "r"))
        XCTAssertTrue(Desk.matches("Go to spammy", "spam"))
        XCTAssertTrue(Desk.matches("Mark unread", ""))
    }

    func testPickedMailIsMarkedAndOpen() {
        var a = letter("a", "Lena <l@x.com>", at: 1), b = letter("b", "Mafe <m@x.com>", at: 2)
        a.text = "first"; b.text = "second"
        let c = Conversation(id: "t", history: "1", letters: [a, b])
        XCTAssertFalse(Page.html(c, me: []).contains("m pick"))
        XCTAssertTrue(Page.html(c, me: [], pick: "a").contains("<details class=\"m pick\" open>"))
    }

    func testNamesWithCommasSurviveTheToField() {
        let a = Address(name: "Enriquez, Sheila", email: "sheila@cocpa.org")
        XCTAssertEqual(a.display, "\"Enriquez, Sheila\" <sheila@cocpa.org>")
        let back = addresses([a.display, Address(name: "Alicia Gelinas", email: "ag@x.org").display].joined(separator: ", "))
        XCTAssertEqual(back, [a, Address(name: "Alicia Gelinas", email: "ag@x.org")])
    }

    func testCollapsedPreviewDropsQuoteHeaders() {
        var plain = letter("1", "Me <me@example.org>", at: 1)
        plain.text = "Thursday works. Can we start at 9:30?\n\nOn Mon, Dec 14, 2026 at 9:00 AM Lena <lena@esade.edu>\nwrote:\n> Hi Pascal"
        plain.snippet = "Thursday works. Can we start at 9:30? On Mon, Dec 14, 2026 at 9:00 AM Lena <lena@esade.edu> wrote: > Hi Pascal"
        XCTAssertEqual(Page.preview(plain), "Thursday works. Can we start at 9:30?")

        var htmlOnly = letter("2", "Lena <lena@esade.edu>", at: 2)
        htmlOnly.html = "<p>Sounds good.</p>"
        htmlOnly.snippet = "Sounds good. On Mon, Dec 14, 2026 at 9:00 AM Pascal <p@rdcl.is> wrote:"
        XCTAssertEqual(Page.preview(htmlOnly), "Sounds good.")

        XCTAssertEqual(Page.stripQuote("Bis morgen! Am 14. Dez. 2026 um 09:00 schrieb Lena:"), "Bis morgen!")
        XCTAssertEqual(Page.stripQuote("FYI ---------- Forwarded message --------- From: Lena"), "FYI")
        XCTAssertEqual(Page.stripQuote("See you on Monday at 9:00"), "See you on Monday at 9:00")
        XCTAssertEqual(Page.stripQuote("---------- Forwarded message --------- From: Lena"), "---------- Forwarded message --------- From: Lena")
    }

    func testSwipePoolsStayInsideTheStroke() {
        let rect = CGRect(x: 0, y: 0, width: 420, height: 26)
        for seed in ["d1", "d2", "d3", "d4", "d5", "emailer", "Inbox zero", "a", "b", "c"] {
            let stroke = Swipe(seed: seed).path(in: rect).boundingRect
            let pools = Swipe(seed: seed, pools: true).path(in: rect).boundingRect
            XCTAssertGreaterThanOrEqual(pools.minX, stroke.minX - 0.5, seed)
            XCTAssertLessThanOrEqual(pools.maxX, stroke.maxX + 0.5, seed)
        }
    }
}

@MainActor
final class PageMemoTests: XCTestCase {
    func testPageIsBuiltAgainOnlyWhenTheThreadOrItsViewChanges() {
        var l = Letter()
        l.id = "a"
        l.text = "Hello"
        var c = Conversation(id: "t", history: "1", letters: [l])
        let first = Mailroom.page(c, me: [], flip: false, pick: nil)
        XCTAssertEqual(Mailroom.page(c, me: [], flip: false, pick: nil), first)
        c.label("UNREAD", true)
        XCTAssertEqual(Mailroom.page(c, me: [], flip: false, pick: nil), Page.html(c, me: []))
        XCTAssertTrue(Mailroom.page(c, me: [], flip: false, pick: "a").contains("m pick"))
    }
}
