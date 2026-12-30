import AppKit
import TextKit
import XCTest
@testable import Emailer

@MainActor final class StylingTests: XCTestCase {
    func testDraftKeepsTheMarkdownThatOutgoingUses() {
        let tv = MarkdownTextView(usingTextLayoutManager: false)
        let styler = Styler()
        tv.setUp(font: Styler.regular, scrolls: false)
        tv.textStorage?.delegate = styler
        tv.layoutManager?.delegate = styler
        tv.presentsLinks = true
        tv.enableCleanMarkdown()
        let source = "**bold** [site](https://example.org) ==literal=="
        tv.string = source
        let lm = tv.layoutManager!
        lm.ensureLayout(for: tv.textContainer!)
        XCTAssertTrue(lm.propertyForGlyph(at: lm.glyphIndexForCharacter(at: 16)).contains(.null))
        XCTAssertFalse(lm.propertyForGlyph(at: lm.glyphIndexForCharacter(at: 37)).contains(.null))
        XCTAssertEqual(tv.string, source)
        XCTAssertEqual(Outgoing.inline(tv.string), #"<b>bold</b> <a href="https://example.org">site</a> ==literal=="#)
    }

    /// Names such as __init__ arrive as typed, and the draft shows them that way.
    func testDoubleUnderscoresAreText() {
        for (text, html) in [("call obj.__init__() now", "call obj.__init__() now"), ("__main__ and ___x___", "__main__ and ___x___"),
                             ("**__init__** and _it_", "<b>__init__</b> and <i>it</i>"), ("run `__init__`", "run __init__"),
                             ("[a__b](https://example.org/__x__/y)", #"<a href="https://example.org/__x__/y">a__b</a>"#),
                             ("https://example.org/__main__.html ok", #"<a href="https://example.org/__main__.html">https://example.org/__main__.html</a> ok"#)] {
            XCTAssertEqual(Outgoing.inline(text), html)
        }
        let s = NSTextStorage(), styler = Styler()
        s.delegate = styler
        s.replaceCharacters(in: NSRange(location: 0, length: 0), with: "__init__ **b**")
        func bold(_ i: Int) -> Bool { (s.attribute(.font, at: i, effectiveRange: nil) as! NSFont).fontDescriptor.symbolicTraits.contains(.bold) }
        XCTAssertFalse(bold(3))
        XCTAssertTrue(bold(11))
    }

    func testIncrementalEditsMatchFreshStyling() {
        let live = NSTextStorage(), styler = Styler()
        live.delegate = styler
        live.replaceCharacters(in: NSRange(location: 0, length: 0),
                               with: "# Title\n- **one**\n*two* 🐝\nme@example.org\nlast")
        for (old, new) in [("one", "a\nb"), ("a\nb", "z"), ("**\n*", " "), ("me@", ""), ("last", "\n**end**"), ("# ", ""), ("\n- ", ""), ("end", "🐝")] {
            let range = (live.string as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound)
            live.replaceCharacters(in: range, with: new)
            let fresh = NSTextStorage(), check = Styler()
            fresh.delegate = check
            fresh.replaceCharacters(in: NSRange(location: 0, length: 0), with: live.string)
            XCTAssertTrue(live.isEqual(to: fresh), "after replacing \(old.debugDescription)")
        }
    }
}
