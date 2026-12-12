import SwiftUI

// Reply all in the main window and New mail in its own window share one composer.
// The body is markdown as typed. The sign-off shows under it, read-only.

@MainActor
final class Draft: ObservableObject {
    /// The message a reply answers, for Gmail's thread and the threading headers.
    struct Parent: Equatable {
        let id: String
        let thread: String
        let messageID: String
        let references: String
    }

    @Published var to = ""
    @Published var cc = ""
    @Published var subject = ""
    @Published var body = "" {
        didSet {
            armed = nil
            if error != nil { error = nil }
        }
    }
    @Published var selection: TextSelection?
    @Published var error: String?
    var parent: Parent?
    /// Read from signature.txt when the draft opens.
    var signOff: [String] = []
    private var armed: Date?

    /// True when the draft can go: nothing typed, or a second esc within three seconds.
    /// A reply fills To, Cc and Subject itself, so only its body counts.
    func mayDiscard() -> Bool {
        let typed = parent == nil ? to + cc + subject + body : body
        if typed.allSatisfy(\.isWhitespace) { return true }
        if let a = armed, Date().timeIntervalSince(a) < 3 { return true }
        armed = Date()
        error = "Press esc again to discard"
        return false
    }

    func clear() {
        to = ""
        cc = ""
        subject = ""
        body = ""
        selection = nil
        error = nil
        parent = nil
    }

    func copy() -> Draft {
        let d = Draft()
        d.take(self)
        return d
    }

    func take(_ o: Draft) {
        to = o.to
        cc = o.cc
        subject = o.subject
        body = o.body
        parent = o.parent
        signOff = o.signOff
    }

    /// ⌘B, ⌘I or ⌘K around the selection, or at the caret.
    func format(_ m: Mark) {
        let all = body.startIndex..<body.endIndex
        var r = body.endIndex..<body.endIndex
        if case .selection(let s)? = selection?.indices { r = s.clamped(to: all) }
        let out = m.apply(body, body.distance(from: body.startIndex, to: r.lowerBound), body.distance(from: body.startIndex, to: r.upperBound))
        body = out.text
        selection = TextSelection(range: body.index(body.startIndex, offsetBy: out.lo)..<body.index(body.startIndex, offsetBy: out.hi))
    }
}

struct Composer: View {
    enum Field: Hashable { case to, cc, subject, body }

    @ObservedObject var c: Carrier
    @ObservedObject var d: Draft
    let isReply: Bool
    @FocusState private var focus: Field?

    var body: some View {
        let people = c.people
        VStack(spacing: 0) {
            Headline(text: isReply ? d.subject : "New mail", side: isReply ? c.place : "", size: isReply ? 22 : 26)
            VStack(alignment: .leading, spacing: 0) {
                RecipientField(label: "To", text: $d.to, people: people, focus: $focus, me: .to).zIndex(3)
                if isReply || !d.cc.isEmpty {
                    RecipientField(label: "Cc", text: $d.cc, people: people, focus: $focus, me: .cc).zIndex(2)
                }
                if !isReply {
                    Line(label: "Subject", editing: focus == .subject) {
                        TextField("", text: $d.subject).focused($focus, equals: .subject).accessibilityLabel("Subject")
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 10)
            .zIndex(1)

            // The editor grows with its text, so the sign-off sits one empty line under the last line typed.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TextEditor(text: $d.body, selection: $d.selection)
                        .font(Theme.sans(15))
                        .lineSpacing(Theme.leading)
                        .foregroundStyle(Theme.ink)
                        .tint(Theme.ink)
                        .scrollDisabled(true)
                        .scrollContentBackground(.hidden)
                        .focused($focus, equals: .body)
                        .onChange(of: d.selection) { DispatchQueue.main.async(execute: followCaret) }
                        .frame(minHeight: 24)
                        .padding(.leading, -5)
                    if !d.signOff.isEmpty {
                        Text(d.signOff.joined(separator: "\n"))
                            .font(Theme.sans(15))
                            .lineSpacing(Theme.leading)
                            .foregroundStyle(Theme.soft)
                            .padding(.top, 24 + Theme.leading)
                            .accessibilityLabel("Sign-off, added to every mail")
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.top, 22)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(QuietScroller())
            }

            HStack(spacing: 18) {
                Hint(key: "esc", label: isReply ? "Discard" : "Close") { c.discard(d) }
                if let e = d.error {
                    Text(firstLine(e)).font(Theme.sans(13)).foregroundStyle(Theme.ink).lineLimit(1).offset(y: Theme.drop(13)).help(e)
                } else {
                    Text("⌘B bold   ⌘I italic   ⌘K link   - list").font(Theme.sans(12)).foregroundStyle(Theme.soft).lineLimit(1).offset(y: Theme.drop(12))
                }
                Spacer(minLength: 12)
                SendKey { c.send(d) }
            }
            .padding(.horizontal, Theme.margin)
            .frame(height: 68)
        }
        .onAppear { focus = isReply || !d.to.isEmpty ? .body : .to }
        .onChange(of: c.composing) { _, on in
            if on && !isReply { focus = d.to.isEmpty ? .to : .body }
        }
    }
}

/// A label and the value you type. The field shows its box only while it has the caret.
private struct Line<Field: View>: View {
    let label: String
    let editing: Bool
    @ViewBuilder let field: Field

    var body: some View {
        HStack(spacing: 0) {
            Text(label).font(Theme.sans(13)).foregroundStyle(Theme.soft).offset(y: Theme.drop(13)).frame(width: 64, alignment: .leading)
            field
                .textFieldStyle(.plain)
                .font(Theme.sans(15))
                .foregroundStyle(Theme.ink)
                .tint(Theme.ink)
                .offset(y: Theme.drop(15))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    if editing {
                        RoundedRectangle(cornerRadius: 8).fill(Theme.key)
                        RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.edge)
                    }
                }
        }
        .frame(height: 32)
    }
}

/// A To or Cc line. Typing a name lists matches from Contacts and Sent mail, best first; ↑ ↓ pick, ↵ or tab take one.
/// Away from the keyboard it shows names only. The addresses are there again on a click.
private struct RecipientField: View {
    let label: String
    @Binding var text: String
    let people: [Person]
    var focus: FocusState<Composer.Field?>.Binding
    let me: Composer.Field
    @State private var pick = 0

    /// What is being typed after the last comma.
    private var fragment: String {
        let f = text.split(separator: ",", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return f.contains("@") ? "" : f
    }

    var body: some View {
        let editing = focus.wrappedValue == me
        let hits = editing ? suggest(people, fragment) : []
        Line(label: label, editing: editing) {
            TextField("", text: $text)
                .accessibilityLabel(label)
                .opacity(editing ? 1 : 0)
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
                .onChange(of: text) { pick = 0 }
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
                .padding(.leading, 64)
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

/// Keeps the caret in view. The editor never scrolls itself, so the outer ScrollView has to follow.
@MainActor private func followCaret() {
    guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
          let outer = tv.enclosingScrollView?.enclosingScrollView,
          let doc = outer.documentView, let win = tv.window else { return }
    let caret = NSRange(location: NSMaxRange(tv.selectedRange()), length: 0)
    let onScreen = tv.firstRect(forCharacterRange: caret, actualRange: nil)
    let r = tv.convert(win.convertFromScreen(onScreen), from: nil)
    doc.scrollToVisible(tv.convert(r.insetBy(dx: -1, dy: -14), to: doc))
}
