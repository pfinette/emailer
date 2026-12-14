import AppKit

/// The cursor in text fields. AppKit sizes its own to Akkurat's tall line box, and once you stop typing it drops
/// below the text. Telex hides it and stands its own on the baseline: a steady yellow bar, cut on a slant
/// like the highlighter's tips.
/// SwiftUI keeps its own field editor, so the bar rides on that editor rather than replacing it.
@MainActor
enum Caret {
    final class Bar: NSView {
        static let width: CGFloat = 3, slant: CGFloat = 2

        override func draw(_ dirty: NSRect) {
            let w = Self.width, s = Self.slant, h = bounds.height
            let p = NSBezierPath()
            p.move(to: .zero)
            p.line(to: NSPoint(x: w, y: 0))
            p.line(to: NSPoint(x: w + s, y: h))
            p.line(to: NSPoint(x: s, y: h))
            p.close()
            Theme.caretNS.setFill()
            p.fill()
        }
    }

    static func install() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main) { n in
            let tv = n.object as? NSTextView
            MainActor.assumeIsolated { if let tv { place(in: tv) } }
        }
        nc.addObserver(forName: NSControl.textDidEndEditingNotification, object: nil, queue: .main) { n in
            let tv = n.userInfo?["NSFieldEditor"] as? NSTextView
            MainActor.assumeIsolated { tv?.subviews.first { $0 is Bar }?.isHidden = true }
        }
    }

    static func place(in tv: NSTextView) {
        guard tv.isFieldEditor, tv.isEditable else { return }
        let bar = tv.subviews.first { $0 is Bar } ?? {
            let b = Bar()
            tv.addSubview(b)
            return b
        }()
        tv.insertionPointColor = .clear
        let r = tv.selectedRange()
        // Reading the layout manager keeps the field editor on TextKit 1, where the baseline is known.
        guard r.length == 0, let lm = tv.layoutManager, let tc = tv.textContainer,
              let font = tv.font ?? tv.typingAttributes[.font] as? NSFont else { return bar.isHidden = true }
        bar.frame = frame(lm, tc, font, at: r.location, origin: tv.textContainerOrigin)
        bar.isHidden = false
        bar.needsDisplay = true
    }

    /// From 3 pt above the capitals to 4 pt below the baseline, wide enough for the slanted bar.
    static func frame(_ lm: NSLayoutManager, _ tc: NSTextContainer, _ font: NSFont, at i: Int, origin o: NSPoint) -> NSRect {
        lm.ensureLayout(for: tc)
        let n = lm.numberOfGlyphs, g = lm.glyphIndexForCharacter(at: i)
        var line = NSRect.zero, x = tc.lineFragmentPadding
        if g < n {
            line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            x = line.minX + lm.location(forGlyphAt: g).x
        } else if n > 0 {
            line = lm.lineFragmentRect(forGlyphAt: n - 1, effectiveRange: nil)
            x = lm.boundingRect(forGlyphRange: NSRange(location: n - 1, length: 1), in: tc).maxX
        }
        let baseline = o.y + line.minY + lm.defaultBaselineOffset(for: font)
        let top = baseline - font.capHeight - 3
        return NSRect(x: (o.x + x).rounded() - 1, y: top, width: Bar.width + Bar.slant, height: baseline + 4 - top)
    }
}
