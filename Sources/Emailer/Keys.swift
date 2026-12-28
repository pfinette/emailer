import SwiftUI

// The keys sheet (? or ⌘/). Keep it in step with the key handler in main.swift.

private typealias Section = (title: String, keys: [(String, String)])

private let anywhere: Section = ("Anywhere", [
    ("C", "New mail"),
    ("/", "Search Gmail"),
    ("⌘K", "Commands"),
    ("⌘L", "Sign-in mail"),
    ("⌘G", "Open in Gmail"),
    ("⌘R", "Deliver the quiet views now"),
    ("Z", "Undo"),
    ("⌘0", "Bring the window back"),
    ("esc", "Lift the cover to the inbox"),
    ("?", "These keys"),
])

private let views: Section = ("Views", [("B", "Back to the inbox"), ("⇥ ⇧⇥", "Next or previous view with mail")] + Box.allCases.map { ("G \($0.key.uppercased())", "Go to \($0.title)") })

private let list: Section = ("List", [
    ("J K ↑ ↓", "Move"),
    ("↵ O", "Open"),
    ("E", "Take out of this view"),
    ("W", "Watch in Dodo, then take out"),
    ("#", "Trash"),
    ("S", "Star or unstar"),
    ("⇧U", "Mark unread"),
    ("M", "Move to the inbox"),
    ("X", "Review unsubscribe request on a second press"),
    ("⌘⌫", "Trash all in a label view"),
    ("esc U", "End a search"),
])

private let thread: Section = ("Thread", [
    ("J K", "Next or previous thread"),
    ("N P", "Pick a mail down or up"),
    ("R", "Reply"),
    ("A", "Reply all"),
    ("F", "Forward"),
    (";", "Expand every mail"),
    ("H", "Text or HTML"),
    ("I", "Load or hide images"),
    ("Space", "Quick Look the files, ⌘S saves one"),
    ("⌘S", "Save this mail's files"),
    ("esc U", "Back to the list"),
])

private let writing: Section = ("Writing", [
    ("⌘↵", "Send"),
    ("esc", "Discard, twice with text"),
    ("⌘⇧C ⌘⇧B", "Add Cc, add Bcc"),
    ("⌘⇧A", "Attach a file"),
    ("⌘B ⌘I", "Bold, italic"),
    ("⌘K", "Link"),
    ("↵", "Continue a list"),
    ("⇥ ⇧⇥", "Nest or un-nest a list item"),
])

private let palette: Section = ("Commands", [
    ("↑ ↓", "Move"),
    ("↵", "Run, or search Gmail"),
    ("esc", "Close"),
])

struct KeysSheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Keys").font(Theme.sans(26)).tracking(26 * -0.017).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 36) {
                column { group(anywhere); group(views); group(palette) }
                column { group(list); group(writing) }
                column { group(thread) }
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 36)
        .padding(.bottom, 32)
        .fixedSize()
        .background(Theme.body)
    }

    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) { content() }.frame(width: 250, alignment: .leading)
    }

    private func group(_ s: Section) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(s.title).font(Theme.sans(13)).foregroundStyle(Theme.soft).padding(.bottom, 6)
            ForEach(s.keys, id: \.0) { key, what in
                HStack(spacing: 10) {
                    Text(key).foregroundStyle(Theme.ink).frame(width: 64, alignment: .leading)
                    Text(what).foregroundStyle(Theme.soft).lineLimit(1)
                }
                .font(Theme.sans(13))
                .frame(height: 22)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
