import SwiftUI
import TextKit

// The reply box, inline above the thread. The body is markdown as typed. The
// sign-off shows under it, read-only, and the quote goes out unseen.

@MainActor
final class Draft: ObservableObject {
    /// The message a reply answers, for Gmail's thread and the threading headers.
    struct Parent: Equatable, Codable {
        let id: String
        let thread: String
        let messageID: String
        let references: String
    }

    /// Names the draft's folder on disk. A copy of the draft keeps it.
    let id: String
    @Published var to = ""
    @Published var cc = ""
    @Published var bcc = ""
    /// ⌘⇧C or ⌘⇧B asks the composer to open that line.
    @Published var ask: Composer.Field?
    @Published var files: [Attachment] = [] { didSet { filesChanged = true } }
    @Published var loadingFiles = 0
    /// True until the files are on disk as they are now.
    var filesChanged = true
    @Published var subject = ""
    @Published var body = "" {
        didSet {
            armed = nil
            if error != nil { error = nil }
        }
    }
    @Published var error: String?
    /// The recipient line showing suggestions, so esc closes them before it touches the draft.
    @Published var suggesting: Composer.Field?
    /// Set by esc. Suggestions stay closed until the line's text changes.
    @Published var hushed = false
    var parent: Parent?
    var quote: Quote?
    /// One of my other addresses to send from. Nil sends from the account's own.
    var from: Address?
    /// Read from signature.txt when the draft opens.
    var signOff: [String] = []
    /// footer.txt's lines, or none. Never shown while writing.
    var footer: [String] = []
    private var armed: Date?

    init(id: String = UUID().uuidString) { self.id = id }

    /// Nothing typed yet. A reply fills To, Cc and Subject itself, so only its body counts. Files count only
    /// if you added them, since a forward's files come along from Gmail and hold no data yet.
    var blank: Bool {
        let fresh = parent == nil || quote?.forward == true
        let typed = fresh ? to + cc + bcc + (quote == nil ? subject : "") + body : bcc + body
        return loadingFiles == 0 && typed.allSatisfy(\.isWhitespace) && files.allSatisfy { $0.data == nil }
    }

    /// True when the draft can go: nothing typed, or a second esc within three seconds.
    func mayDiscard() -> Bool {
        if blank { return true }
        if let a = armed, Date().timeIntervalSince(a) < 3 { return true }
        armed = Date()
        error = "Press esc again to discard"
        return false
    }

    func copy() -> Draft {
        let d = Draft(id: id)
        d.take(self)
        return d
    }

    func take(_ o: Draft) {
        to = o.to
        cc = o.cc
        bcc = o.bcc
        files = o.files
        filesChanged = o.filesChanged
        subject = o.subject
        body = o.body
        parent = o.parent
        quote = o.quote
        from = o.from
        signOff = o.signOff
        footer = o.footer
    }
}

struct Composer: View {
    enum Field: Hashable { case to, cc, bcc, subject, body }

    /// Distance from the composer's inner left edge to the shared vertical text axis (right-aligned label + gap).
    static func labelWidth(isReply: Bool) -> CGFloat { isReply ? 44 : 54 }
    static func axis(isReply: Bool) -> CGFloat { labelWidth(isReply: isReply) + 16 }

    @ObservedObject var c: Desk
    @ObservedObject var d: Draft
    let isReply: Bool
    /// The most height the box may take. It takes less when the text is short, so the thread shows under it.
    var cap: CGFloat = .infinity
    /// A reply sits on its own sheet, a step lighter than the thread under it.
    var sheet = false
    @FocusState private var focus: Field?
    @State private var textHeight: CGFloat = 80
    @State private var headHeight: CGFloat = 0
    /// Cc and Bcc lines opened on purpose. A line with names in it shows anyway.
    @State private var opened: Set<Field> = []

    var body: some View {
        let people = c.people
        let inset: CGFloat = sheet ? 20 : Theme.margin
        let labelWidth = Self.labelWidth(isReply: isReply)
        let textLead = inset + Self.axis(isReply: isReply)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if let f = d.from {
                    Line(label: "From", width: labelWidth, editing: false) { Text(f.email).foregroundStyle(Theme.soft) }
                }
                let folded = [Field.cc, .bcc].filter { !shows($0) }
                RecipientField(label: "To", labelWidth: labelWidth, text: $d.to, people: people, focus: $focus, me: .to, suggesting: $d.suggesting, hushed: $d.hushed, reserve: folded.isEmpty ? 0 : 72)
                    .overlay(alignment: .trailing) {
                        HStack(spacing: 12) {
                            ForEach(folded, id: \.self) { f in
                                Unfold(label: f == .cc ? "Cc" : "Bcc", key: f == .cc ? "⌘⇧C" : "⌘⇧B") { open(f) }
                            }
                        }
                        .padding(.trailing, 10)
                    }
                    .zIndex(4)
                if shows(.cc) { RecipientField(label: "Cc", labelWidth: labelWidth, text: $d.cc, people: people, focus: $focus, me: .cc, suggesting: $d.suggesting, hushed: $d.hushed).zIndex(3) }
                if shows(.bcc) { RecipientField(label: "Bcc", labelWidth: labelWidth, text: $d.bcc, people: people, focus: $focus, me: .bcc, suggesting: $d.suggesting, hushed: $d.hushed).zIndex(2) }
                if !isReply {
                    Line(label: "Subject", width: labelWidth, editing: focus == .subject) {
                        TextField("", text: $d.subject).focused($focus, equals: .subject).accessibilityLabel("Subject")
                    }
                }
                if !d.files.isEmpty || d.loadingFiles > 0 { Files(d: d, labelWidth: labelWidth) }
            }
            .padding(.horizontal, inset)
            .padding(.top, 10)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
            .zIndex(1)

            // The editor grows with its text, so the sign-off sits one empty line under the last line typed.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MailBody(text: $d.body)
                        .focused($focus, equals: .body)
                    if !d.signOff.isEmpty {
                        Text(d.signOff.joined(separator: "\n"))
                            .font(Theme.mono(15))
                            .lineSpacing(Theme.monoLeading)
                            .foregroundStyle(Theme.soft)
                            .padding(.top, 25)
                            .accessibilityLabel("Sign-off, added to every mail")
                    }
                }
                .padding(.leading, textLead)
                .padding(.trailing, inset)
                .padding(.top, 26)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(QuietScroller())
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
            }
            .frame(height: cap.isFinite ? max(48, min(textHeight, cap - headHeight)) : nil)
        }
        .background { if sheet { RoundedRectangle(cornerRadius: 8).fill(Theme.sheet) } }
        .padding(.horizontal, sheet ? Theme.margin - 20 : 0)
        .dropDestination(for: URL.self) { urls, _ in
            c.attach(urls.filter(\.isFileURL), to: d)
            return true
        }
        .onChange(of: d.ask) { if let f = d.ask { d.ask = nil; open(f) } }
        // An empty Cc or Bcc folds away again once the cursor leaves it.
        .onChange(of: focus) { old, _ in
            if let old, opened.contains(old), (old == .cc ? d.cc : d.bcc).trimmingCharacters(in: .whitespaces).isEmpty {
                opened.remove(old)
            }
        }
        .onAppear {
            let start: Field = d.to.isEmpty ? .to : .body
            focus = start
            // A new window turns key only after it appears and can take the cursor back then, so set it once more.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard focus == nil || focus == start, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return }
                focus = nil
                DispatchQueue.main.async { focus = start }
            }
        }
    }
}

/// The files going out, each with a × that takes it off.
private struct Files: View {
    @ObservedObject var d: Draft
    let labelWidth: CGFloat

    var body: some View {
        // One file to a line, each as tall as the lines above.
        HStack(alignment: .top, spacing: 6) {
            Text("Files").font(Theme.sans(13)).foregroundStyle(Theme.soft).frame(width: labelWidth, height: 34, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                if d.loadingFiles > 0 { Text("Attaching…").foregroundStyle(Theme.soft) }
                ForEach(Array(d.files.enumerated()), id: \.offset) { i, f in
                    HStack(spacing: 6) {
                        Text(f.name).foregroundStyle(Theme.ink).truncationMode(.middle)
                        if let n = f.data?.count { Text(size(n)).foregroundStyle(Theme.soft).fixedSize() }
                        Button { d.files.remove(at: i) } label: { Text("×").foregroundStyle(Theme.soft) }
                            .buttonStyle(.plain).focusable(false).accessibilityLabel("Remove \(f.name)")
                    }
                    .lineLimit(1)
                    .frame(height: 34)
                }
            }
            .font(Theme.sans(15))
            .padding(.horizontal, 10)
        }
    }

    private func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
}

/// The mail body, as tall as its text. It takes text drags only, so a dropped file attaches instead of pasting its path.
private struct MailBody: NSViewRepresentable {
    @Binding var text: String

    final class TextView: MarkdownTextView {
        /// Held here because NSTextStorage keeps its delegate weakly.
        let styler = Styler()

        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

        /// A new line makes the editor taller after AppKit has scrolled to the cursor, so this scrolls again once the page has grown too.
        override func setFrameSize(_ size: NSSize) {
            let grew = size.height > frame.height
            super.setFrameSize(size)
            guard grew, window?.firstResponder === self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                scrollRangeToVisible(selectedRange())
            }
        }

        /// ⇧Return leaves a list alone.
        override func insertNewline(_ sender: Any?) {
            if NSApp.currentEvent?.type == .keyDown, NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                insertNewlineIgnoringFieldEditor(sender)
            } else { super.insertNewline(sender) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> TextView {
        let tv = TextView(usingTextLayoutManager: false)
        tv.setUp(font: Styler.regular, scrolls: false)
        tv.typingAttributes = Styler.base
        tv.textStorage?.delegate = tv.styler
        tv.layoutManager?.delegate = tv.styler
        tv.presentsLinks = true
        tv.enableCleanMarkdown()
        tv.marksChanged = { [weak tv] in tv?.invalidateIntrinsicContentSize() }
        tv.delegate = context.coordinator
        tv.string = text
        return tv
    }

    func updateNSView(_ tv: TextView, context: Context) {
        context.coordinator.parent = self
        guard tv.string != text else { return }
        tv.string = text
        // Old undo steps would edit the new text in the wrong places.
        tv.undoManager?.removeAllActions()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: TextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: max(tv.fittingHeight(width: width), 24))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MailBody
        init(_ parent: MailBody) { self.parent = parent }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

final class Styler: NSObject, NSTextStorageDelegate, NSLayoutManagerDelegate {
    func layoutManager(_ lm: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>, properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        InlineLink.render(lm, glyphs: glyphs, properties: properties, indexes: characterIndexes, font: font, range: range)
    }

    static var regular: NSFont { Theme.monoNS(15) }

    /// 25 pt lines, matching the sign-off under it and the plain-text reader.
    static var base: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        let line = ceil(regular.ascender - regular.descender + regular.leading)
        // Emoji would make their line taller.
        p.maximumLineHeight = line
        p.lineSpacing = max(0, 25 - line)
        return [.font: regular, .foregroundColor: NSColor(Theme.ink), .paragraphStyle: p]
    }

    func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        let text = s.string
        let area = (text as NSString).stylingRange(around: range)
        s.setAttributes(Self.base, range: area)

        // Outgoing mail leaves double equals and double underscores in the text.

        MarkdownStyler.styleInline(s, area: area, claimed: NSMutableIndexSet(), ink: NSColor(Theme.ink),
                                   soft: NSColor(Theme.soft), quiet: NSColor.labelColor.withAlphaComponent(0.08),
                                   highlights: false, underscoreBold: false)
        // Resetting the font drops the fallback fonts AppKit chose, so emoji vanish until it picks them again.
        s.fixAttributes(in: area)
    }
}

/// A draft's keys, in the window's footer where the reader's keys sit.
struct ComposerBar: View {
    @ObservedObject var c: Desk
    @ObservedObject var d: Draft
    let isReply: Bool

    var body: some View {
        HStack(spacing: 18) {
            Hint(key: "esc", label: isReply ? "Discard" : "Close") { c.discard(d) }
            Hint(key: "⌘⇧A", label: "Attach") { c.pickFiles(for: d) }
            if let e = d.error {
                Text(firstLine(e)).font(Theme.sans(13)).foregroundStyle(Theme.ink).lineLimit(1).offset(y: Theme.drop(13)).help(e)
            }
            Spacer(minLength: 12)
            SendKey { c.send(d) }
        }
        .padding(.horizontal, Theme.margin)
        .frame(height: 68)
    }
}

/// A label hung right-aligned in the left margin, and the value you type on the shared vertical axis.
/// The field shows its box only while it has the caret.
private struct Line<Field: View>: View {
    let label: String
    let width: CGFloat
    let editing: Bool
    @ViewBuilder let field: Field

    var body: some View {
        HStack(spacing: 6) {
            // No drop here: a text field's cursor moves with an offset and would sit low in the box.
            Text(label).font(Theme.sans(13)).foregroundStyle(Theme.soft).frame(width: width, alignment: .trailing)
            field
                .textFieldStyle(.plain)
                .font(Theme.sans(15))
                .foregroundStyle(Theme.ink)
                .tint(Color(.caret))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background {
                    if editing {
                        RoundedRectangle(cornerRadius: 8).fill(Theme.key)
                        RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.edge)
                    }
                }
        }
        .frame(height: 34)
    }
}

/// A To, Cc or Bcc line. Typing a name lists matches from Contacts; ↑ ↓ pick, ↵ or tab take one.
/// Away from the keyboard it shows names only. The addresses are there again on a click.
private struct RecipientField: View {
    let label: String
    let labelWidth: CGFloat
    @Binding var text: String
    let people: [Person]
    var focus: FocusState<Composer.Field?>.Binding
    let me: Composer.Field
    @Binding var suggesting: Composer.Field?
    @Binding var hushed: Bool
    /// Room kept at the end of the line for the Cc and Bcc words.
    var reserve: CGFloat = 0
    @State private var pick = 0

    /// What is being typed after the last comma.
    private var fragment: String {
        let f = text.split(separator: ",", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return f.contains("@") ? "" : f
    }

    var body: some View {
        let editing = focus.wrappedValue == me
        let hits = editing && !hushed ? suggest(people, fragment) : []
        Line(label: label, width: labelWidth, editing: editing) {
            TextField("", text: $text)
                .accessibilityLabel(label)
                // Clear, not hidden, so a click still lands in the field.
                .foregroundStyle(editing ? Theme.ink : .clear)
                .overlay(alignment: .leading) {
                    if !editing {
                        Text(addresses(text).map { $0.name.isEmpty ? $0.email : $0.name }.joined(separator: ", "))
                            .lineLimit(1).allowsHitTesting(false)
                    }
                }
                .focused(focus, equals: me)
                .onKeyPress(.downArrow) { step(1, hits) }
                .onKeyPress(.upArrow) { step(-1, hits) }
                .onKeyPress(.return) { take(hits) }
                .onKeyPress(.tab) { take(hits) }
                .onChange(of: text) { pick = 0; hushed = false }
                .onChange(of: hits.isEmpty, initial: true) { _, none in
                    if !none { suggesting = me } else if suggesting == me { suggesting = nil }
                }
                .padding(.trailing, reserve)
        }
        .overlay(alignment: .topLeading) {
            if !hits.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(hits.enumerated()), id: \.offset) { i, p in
                        HStack(spacing: 12) {
                            Text(p.name.isEmpty ? p.email : p.name).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            if !p.name.isEmpty { Text(p.email).foregroundStyle(Theme.soft) }
                        }
                        .font(Theme.sans(13))
                        .lineLimit(1)
                        .offset(y: Theme.drop(13))
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 6).fill(i == pick ? Theme.pick : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { accept(p) }
                    }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.key).shadow(color: .black.opacity(0.12), radius: 9, y: 6))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.edge))
                .padding(.leading, labelWidth + 6)
                .offset(y: 35)
            }
        }
    }

    private func step(_ by: Int, _ hits: [Person]) -> KeyPress.Result {
        guard !hits.isEmpty else { return .ignored }
        pick = min(max(pick + by, 0), hits.count - 1)
        return .handled
    }

    private func take(_ hits: [Person]) -> KeyPress.Result {
        guard hits.indices.contains(pick) else { return .ignored }
        accept(hits[pick])
        return .handled
    }

    private func accept(_ p: Person) {
        let head = text.lastIndex(of: ",").map { String(text[...$0]) + " " } ?? ""
        text = head + p.display + ", "
    }
}


extension Composer {
    private func shows(_ f: Field) -> Bool {
        opened.contains(f) || focus == f || !(f == .cc ? d.cc : d.bcc).trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Shows the line first, so it exists by the time the cursor goes there.
    private func open(_ f: Field) {
        opened.insert(f)
        DispatchQueue.main.async { focus = f }
    }
}

/// "Cc" or "Bcc" at the end of the To line. A click opens that line.
private struct Unfold: View {
    let label: String
    let key: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Theme.sans(13))
                .foregroundStyle(hover ? Theme.ink : Theme.soft)
                .offset(y: Theme.drop(13))
                .fixedSize()
                .frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help("Add \(label) \(key)")
        .accessibilityLabel("Add \(label)")
    }
}
