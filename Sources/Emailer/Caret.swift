import AppKit

/// The cursor in text fields and the mail body: a steady blue underscore under the next letter, as in a terminal.
/// Emailer hides AppKit's cursor and lays its own under the baseline. It rides on the text view SwiftUI made
/// rather than replacing it, and shows only in the window you type in.
@MainActor
enum Caret {
    final class Bar: NSView {
        static let thickness: CGFloat = 3

        override func draw(_ dirty: NSRect) {
            Theme.caretNS.setFill()
            bounds.fill()
        }
    }

    static func install() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main) { n in
            let tv = n.object as? NSTextView
            MainActor.assumeIsolated { if let tv { place(in: tv); follow(tv) } }
        }
        nc.addObserver(forName: NSControl.textDidEndEditingNotification, object: nil, queue: .main) { n in
            let tv = n.userInfo?["NSFieldEditor"] as? NSTextView
            MainActor.assumeIsolated { if let tv { hide(in: tv) } }
        }
        nc.addObserver(forName: NSText.didEndEditingNotification, object: nil, queue: .main) { n in
            let tv = n.object as? NSTextView
            MainActor.assumeIsolated { if let tv { hide(in: tv) } }
        }
        // A window that loses the keyboard loses its cursor.
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { n in
                let w = n.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let tv = w?.firstResponder as? NSTextView else { return }
                    w?.isKeyWindow == true ? place(in: tv) : hide(in: tv)
                }
            }
        }
    }

    /// Keeps the body's caret in view, up and down. The body never scrolls itself, so every scroll view
    /// around it follows instead. A turn later, once a new line has grown the editor.
    private static func follow(_ tv: NSTextView) {
        guard !tv.isFieldEditor, tv.isEditable else { return }
        DispatchQueue.main.async {
            guard let r = caretRect(tv)?.insetBy(dx: -1, dy: -14) else { return }
            // scrollToVisible stops at the nearest clip view, the editor's own, which never scrolls.
            var v = tv.superview
            while let x = v {
                if let doc = (x as? NSClipView)?.documentView { doc.scrollToVisible(tv.convert(r, to: doc)) }
                v = x.superview
            }
            // TextKit 2 draws only what its viewport saw, and an outer scroll doesn't move that viewport.
            tv.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
    }

    /// The caret's line in the text view, from TextKit 2's layout. firstRect(forCharacterRange:) drifts
    /// with the outer scroll here, so it can't be used.
    static func caretRect(_ tv: NSTextView) -> NSRect? {
        guard let tlm = tv.textLayoutManager, let end = tlm.textSelections.first?.textRanges.last?.endLocation else { return nil }
        var rect: CGRect?
        tlm.ensureLayout(for: tlm.documentRange)
        tlm.enumerateTextSegments(in: NSTextRange(location: end), type: .selection, options: .rangeNotRequired) { _, r, _, _ in
            rect = r
            return false
        }
        let o = tv.textContainerOrigin
        return rect.map { $0.offsetBy(dx: o.x, dy: o.y) }
    }

    private static func hide(in tv: NSTextView) {
        tv.subviews.first { $0 is Bar }?.isHidden = true
    }

    static func place(in tv: NSTextView) {
        guard tv.isEditable else { return }
        let bar = tv.subviews.first { $0 is Bar } ?? Bar()
        // TextKit 2 adds a view per paragraph, so the bar comes back to the top each time.
        tv.addSubview(bar, positioned: .above, relativeTo: nil)
        tv.insertionPointColor = .clear
        // AppKit shows its own indicator again after each edit, so it also goes clear and fully transparent.
        for case let i as NSTextInsertionIndicator in tv.subviews {
            i.displayMode = .hidden
            i.color = .clear
            i.alphaValue = 0
        }
        let r = tv.selectedRange()
        guard r.length == 0, tv.window?.isKeyWindow == true, tv.window?.firstResponder === tv,
              let font = tv.typingAttributes[.font] as? NSFont ?? tv.font else { return bar.isHidden = true }
        // The field editor stays on TextKit 1, the body on TextKit 2. Reading the other layout manager switches it over.
        let f = tv.isFieldEditor
            ? tv.layoutManager.flatMap { lm in tv.textContainer.map { frame(lm, $0, font, at: r.location, origin: tv.textContainerOrigin) } }
            : bodyFrame(tv, font)
        guard let f else { return bar.isHidden = true }
        bar.frame = f
        bar.isHidden = false
        bar.needsDisplay = true
    }

    /// One letter wide, 1 pt under the baseline, so it fits the 4 pt a field line has below it.
    static func underscore(x: CGFloat, baseline: CGFloat, _ font: NSFont) -> NSRect {
        let w = ("n" as NSString).size(withAttributes: [.font: font]).width.rounded()
        return NSRect(x: x.rounded(), y: (baseline + 1).rounded(), width: w, height: Bar.thickness)
    }

    static func frame(_ lm: NSLayoutManager, _ tc: NSTextContainer, _ font: NSFont, at i: Int, origin o: NSPoint) -> NSRect {
        lm.ensureLayout(for: tc)
        let n = lm.numberOfGlyphs, g = lm.glyphIndexForCharacter(at: i)
        var line = NSRect.zero, x = tc.lineFragmentPadding
        if g < n {
            line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            x = line.minX + lm.location(forGlyphAt: g).x
        } else if !lm.extraLineFragmentRect.isEmpty {
            // After a final newline the cursor sits on the empty line below.
            line = lm.extraLineFragmentRect
        } else if n > 0 {
            line = lm.lineFragmentRect(forGlyphAt: n - 1, effectiveRange: nil)
            x = lm.boundingRect(forGlyphRange: NSRange(location: n - 1, length: 1), in: tc).maxX
        }
        return underscore(x: o.x + x, baseline: o.y + line.minY + lm.defaultBaselineOffset(for: font), font)
    }

    /// The body's line starts at the top of the caret's rect, and the baseline sits one ascender below.
    static func bodyFrame(_ tv: NSTextView, _ font: NSFont) -> NSRect? {
        caretRect(tv).map { underscore(x: $0.minX, baseline: $0.minY + font.ascender, font) }
    }
}
