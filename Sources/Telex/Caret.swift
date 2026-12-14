import AppKit

/// The cursor in text fields. AppKit sizes its own to Akkurat's tall line box, and once you stop typing it drops
/// below the text. Telex hides it and stands a steady bar on the baseline at cap height instead.
/// SwiftUI keeps its own field editor, so the bar rides on that editor rather than replacing it.
@MainActor
enum Caret {
    final class Bar: NSView {}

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
            b.wantsLayer = true
            tv.addSubview(b)
            return b
        }()
        tv.insertionPointColor = .clear
        let r = tv.selectedRange()
        // Reading the layout manager keeps the field editor on TextKit 1, where the baseline is known.
        guard r.length == 0, let lm = tv.layoutManager, let tc = tv.textContainer,
              let font = tv.font ?? tv.typingAttributes[.font] as? NSFont else { return bar.isHidden = true }
        bar.frame = frame(lm, tc, font, at: r.location, origin: tv.textContainerOrigin)
        tv.effectiveAppearance.performAsCurrentDrawingAppearance { bar.layer?.backgroundColor = Theme.inkNS.cgColor }
        bar.isHidden = false
    }

    /// From 3 pt above the capitals to 4 pt below the baseline, 2 pt wide.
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
        return NSRect(x: (o.x + x).rounded(), y: top, width: 2, height: baseline + 4 - top)
    }
}
