import AppKit
import SwiftUI
import XCTest
@testable import GmailKit
@testable import Emailer

private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor final class ComposerTests: XCTestCase {
    private func textViews(_ v: NSView) -> [NSTextView] { ((v as? NSTextView).map { [$0] } ?? []) + v.subviews.flatMap(textViews) }

    func testThePageFollowsTheCursorAsTheMailGrows() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "emailer-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = Desk(gmail: Gmail(client: OAuthClient(id: "x", secret: "x"), refresh: "x"), drafts: dir)
        let d = Draft()
        d.to = "dana@example.com"
        d.subject = "The ferry"
        d.body = (1...40).map { "line \($0)" }.joined(separator: "\n")
        let w = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Composer(c: desk, d: d, isReply: false))
        w.orderFront(nil)
        defer { w.orderOut(nil) }
        RunLoop.main.run(until: Date() + 1)

        let tv = try XCTUnwrap(textViews(w.contentView!).first { $0.isEditable && !$0.isFieldEditor })
        XCTAssertTrue(w.firstResponder === tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        for _ in 0..<5 {
            tv.insertNewline(nil)
            tv.insertText("more", replacementRange: tv.selectedRange())
            RunLoop.main.run(until: Date() + 0.15)
        }
        XCTAssertTrue(d.body.hasSuffix("more\nmore"))
        let last = tv.layoutManager!.lineFragmentRect(forGlyphAt: tv.layoutManager!.numberOfGlyphs - 1, effectiveRange: nil)
        XCTAssertGreaterThan(last.maxY, tv.visibleRect.height)
        XCTAssertGreaterThanOrEqual(tv.visibleRect.maxY, last.maxY)
    }
}
