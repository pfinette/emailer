import AppKit
import Combine
import SwiftUI

// Emailer: Gmail triage, one key per action. Emailer Mini says when mail has come;
// Emailer is where it gets read, answered, archived or trashed.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let desk = Desk()
    private var window: NSWindow!
    /// The new mail window, while there is a new mail.
    private var composer: NSWindow?
    private var keys: NSWindow?
    /// True when emailer://new started Emailer: only the new mail shows, and Emailer quits once it's sent or dropped.
    /// Asking for the inbox ends it.
    private var brief = false
    /// When g was pressed, for g i, g s and the other views.
    private var gAt: Date?
    private var watch: AnyCancellable?
    /// The window's frame before a reply widened it, and after.
    private var widened: (from: NSRect, to: NSRect)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // EMAILER_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["EMAILER_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        installMenu()
        Mailroom.warm()

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 760, height: 640)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Emailer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.bodyNS
        // Wide enough for the reader's keys on one line.
        window.contentMinSize = NSSize(width: 600, height: 400)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RootView(d: desk))
        host.sizingOptions = []
        window.contentView = host
        Caret.install()
        // The same size and place at every launch. AppKit's center sits a little above the middle.
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        window.setContentSize(NSSize(width: min(820, screen.width * 0.8), height: min(780, screen.height * 0.8)))
        window.center()
        // A demo run for screenshots leaves the keyboard where it is.
        if !brief {
            if desk.demo { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
        }
        if !desk.demo { NSApp.activate() }

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Press(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
        Mailroom.onMail = { [weak desk] m in desk?.write(to: m) }
        Mailroom.onFile = { [weak desk] m, i in desk?.peek(message: m, index: i) }
        watch = desk.$compose.receive(on: RunLoop.main).sink { [weak self] d in self?.showNewMail(d) }
        desk.onReply = { [weak self] on in self?.makeRoom(on) }
        desk.onKeys = { [weak self] in self?.showKeys() }
        desk.demoStart()
        takeMailLinks()
        if ProcessInfo.processInfo.environment["EMAILER_DEMO"] == "keys" { showKeys() }
    }

    /// Becomes the default app for mailto: links, once, so an address clicked anywhere starts a mail here.
    /// macOS makes the change without a prompt. A later choice in Mail's settings sticks.
    private func takeMailLinks() {
        let asked = "mailtoAsked"
        guard !desk.demo, desk.phase == .ready, Bundle.main.bundleIdentifier == "local.emailer", !UserDefaults.standard.bool(forKey: asked) else { return }
        UserDefaults.standard.set(true, forKey: asked)
        Task { try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") }
    }

    /// Open drafts go to disk, and a quit waits for mail on its way to Gmail. A refused mail calls the quit off and shows.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if desk.attaching { desk.flash("Wait for attachments before quitting"); return .terminateCancel }
        desk.keepDrafts()
        guard desk.busy else { return .terminateNow }
        Task {
            let quit = await desk.settle()
            // A mail refused in a brief run comes back in its own window. Without a sign-in, only the inbox can help.
            if !quit, !brief || desk.compose == nil || desk.phase != .ready { showInbox() }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    /// A reply widens the window for its column and centers it, as at launch. Sent or discarded, the window goes back, unless you resized it meanwhile.
    private func makeRoom(_ on: Bool) {
        if on {
            guard !window.styleMask.contains(.fullScreen), let screen = window.screen ?? NSScreen.main,
                  let width = Beside.grown(window.frame.width, on: screen.visibleFrame.width) else { return }
            let from = window.frame
            window.setFrame(NSRect(origin: from.origin, size: NSSize(width: width, height: from.height)), display: false)
            window.center()
            widened = (from, window.frame)
        } else if let (from, to) = widened {
            widened = nil
            let now = window.frame
            guard now.size == to.size else { return }
            // A window you moved stays where you put it.
            window.setFrame(now == to ? from : NSRect(origin: now.origin, size: from.size), display: false)
        }
    }

    /// Opens a window for each new mail and closes it once the mail is sent or dropped.
    private func showNewMail(_ d: Draft?) {
        guard let d else {
            composer?.orderOut(nil)
            composer = nil
            // A draft that waited its turn may have taken this one's place.
            if brief, desk.compose == nil { NSApp.terminate(nil) }
            return
        }
        if composer == nil {
            let w = NSWindow(
                contentRect: NSRect(origin: .zero, size: NSSize(width: 640, height: 560)),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            w.title = "New mail"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.backgroundColor = Theme.bodyNS
            w.contentMinSize = NSSize(width: 520, height: 400)
            w.isReleasedWhenClosed = false
            w.delegate = self
            if brief { w.center() } else { w.setFrameTopLeftPoint(NSPoint(x: window.frame.minX + 40, y: window.frame.maxY - 40)) }
            composer = w
        }
        composer?.contentView = NSHostingView(rootView: NewMail(c: desk, d: d))
        if desk.demo { composer?.orderFrontRegardless() } else { composer?.makeKeyAndOrderFront(nil) }
    }

    /// The close button on a new mail asks as esc does.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === composer, let d = desk.compose else { return true }
        desk.discard(d)
        return false
    }

    /// The Dock icon, opening Emailer again, or switching to it with no window open brings the inbox back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showInbox()
        return false
    }

    /// emailer://inbox, from a click on Emailer Mini's dot: the inbox, read fresh. emailer://thread/<id>, from a todo
    /// in Dodo: that thread. mailto: a new mail. emailer://new, from Alfred: a new mail, and nothing else if Emailer
    /// wasn't running. A reply in progress stays as it is.
    /// On a cold start the link can arrive before the window exists, so showInbox() tolerates a missing window.
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls {
            if let m = Mailto(u) {
                desk.write(to: m)
                composer?.makeKeyAndOrderFront(nil)
                continue
            }
            if u.host == "new" {
                desk.newMail()
                // No window yet means this link started Emailer. Without a sign-in there is no new mail, so the inbox shows.
                if window == nil { brief = desk.compose != nil }
                if desk.compose == nil { showInbox() } else { composer?.makeKeyAndOrderFront(nil) }
                continue
            }
            if u.host == "inbox" { desk.showInbox() }
            if u.host == "thread" { desk.openThread(u.lastPathComponent) }
            showInbox()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !brief, window?.isVisible == false, composer?.isVisible != true { showInbox() }
    }

    @objc private func palette() { showInbox(); desk.openPalette() }
    @objc private func searchGmail() { showInbox(); desk.openPalette(find: true) }
    @objc private func signInMail() { showInbox(); desk.signInMail() }
    @objc private func openGmail() { desk.openGmail() }

    @objc private func showInbox() {
        brief = false
        window?.makeKeyAndOrderFront(nil)
    }

    /// Every key, in a window of its own so it can stay open beside the inbox.
    @objc private func showKeys() {
        if keys == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Keys"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.backgroundColor = Theme.bodyNS
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: KeysSheet())
            w.setContentSize(w.contentView!.fittingSize)
            w.center()
            keys = w
        }
        if desk.demo { keys?.orderFrontRegardless() } else { keys?.makeKeyAndOrderFront(nil) }
    }

    private struct Press: Sendable {
        let code: UInt16
        let chars: String
        let flags: NSEvent.ModifierFlags
        let repeats: Bool
    }

    /// Gmail's keys. In a reply only esc, ⌘↵ and the three marks are Emailer's; every other key is typing.
    /// Moves repeat while held; actions don't, so a held E archives one thread, not twenty.
    private func key(_ e: Press) -> Bool {
        let d = desk
        let cmd = e.flags.contains(.command)
        if NSApp.keyWindow === keys, e.code == 53 || e.chars == "?" || cmd && e.chars == "/" { keys?.close(); return true }
        if cmd, e.chars == "/" { showKeys(); return true }
        if cmd, e.chars == "s", let url = Peek.shared.shown { d.save(shown: url); return true }
        let draft = NSApp.keyWindow === composer ? d.compose : NSApp.keyWindow === window && d.mode == .reply ? d.reply : nil
        if let r = draft {
            switch (e.code, e.chars.lowercased(), cmd) {
            case (53, _, _) where r.suggesting != nil: r.hushed = true
            case (53, _, _): d.discard(r)
            case (36, _, true), (76, _, true): d.send(r)
            case (_, "c", true) where e.flags.contains(.shift): r.ask = .cc
            case (_, "b", true) where e.flags.contains(.shift): r.ask = .bcc
            case (_, "a", true) where e.flags.contains(.shift): d.pickFiles(for: r)
            case (_, "b", true) where mark(.bold), (_, "i", true) where mark(.italic), (_, "k", true) where mark(.link): break
            default: return listKey(e)
            }
            return true
        }
        guard NSApp.keyWindow === window, d.phase == .ready else { return false }
        if d.palette != nil {
            let n = d.paletteItems.count
            switch e.code {
            case 53: d.closePalette()
            case 125: d.paletteSel = min(d.paletteSel + 1, max(n - 1, 0))
            case 126: d.paletteSel = max(d.paletteSel - 1, 0)
            case 36, 76: d.runPalette()
            default: return cmd && e.chars == "k" ? { d.closePalette(); return true }() : false
            }
            return true
        }
        if cmd, e.chars == "k" { d.openPalette(); return true }
        if cmd, e.chars == "l" { d.signInMail(); return true }
        if cmd, e.chars == "g" { d.openGmail(); return true }
        if d.showsCover {
            // Only keys that show no mail. Everything else waits until esc lifts the cover.
            guard e.flags.isDisjoint(with: [.command, .control, .option]), !e.repeats else { return false }
            switch (e.code, e.chars) {
            case (53, _): d.uncover()
            case (_, "c"): d.newMail(); composer?.makeKeyAndOrderFront(nil)
            case (_, "/"): d.openPalette(find: true)
            case (_, "?"): showKeys()
            default: return false
            }
            return true
        }
        if cmd, e.chars == "s", d.mode == .read { d.saveFiles(); return true }
        if cmd, e.chars == "r", e.flags.isDisjoint(with: [.shift, .option, .control]) { d.deliverNow(); return true }
        if cmd, e.code == 51 { d.trashAll(); return true }
        guard e.flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if e.code != 48 { d.cancelTab() }
        if let t = gAt {
            gAt = nil
            if Date().timeIntervalSince(t) < 1.5, let b = Box.allCases.first(where: { $0.key == e.chars }) { d.go(b); return true }
        }
        let list = d.mode == .list
        switch (e.code, e.chars) {
        // In a thread the arrows and Space scroll it; j and k step to the next and previous thread.
        case (_, "j"),
             (125, _) where list: d.move(1)
        case (_, "k"),
             (126, _) where list: d.move(-1)
        case _ where e.repeats: return false
        case (36, _) where list, (76, _) where list, (_, "o") where list: d.open()
        case (53, _) where !list, (_, "u") where !list: d.back()
        case (53, _), (_, "u"): d.endSearch()
        case (_, "/"): d.openPalette(find: true)
        case (_, "e"): d.act(.archive)
        case (_, "w"): d.startWatch()
        case (_, "x"): d.unsubscribe()
        case (_, "#"): d.act(.trash)
        case (_, "s"): d.act(.star)
        case (_, "U"): d.act(.unread)
        case (_, "z"): d.undo()
        case (_, "r"): d.open(); d.startReply(all: false)
        case (_, "a"): d.open(); d.startReply(all: true)
        case (_, ";"): d.expandAll()
        case (_, "f"): d.open(); d.startForward()
        case (_, "g"): gAt = Date()
        case (_, "b"): d.showInbox()
        case (48, _) where list: d.cycle(e.flags.contains(.shift) ? -1 : 1)
        case (_, "m"): d.act(.inbox)
        case (_, "c"): d.newMail(); composer?.makeKeyAndOrderFront(nil)
        case (49, _) where !list && !d.files.isEmpty: d.peek()
        case (_, "i"): d.toggleImages()
        case (_, "h"): d.toggleView()
        case (_, "n"): d.pick(1)
        case (_, "p"): d.pick(-1)
        case (_, "?"): showKeys()
        default: return false
        }
        return true
    }

    /// ⌘B, ⌘I and ⌘K in the mail body, as one change ⌘Z takes back. Elsewhere they do nothing.
    private func mark(_ m: Mark) -> Bool {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, !tv.isFieldEditor else { return false }
        let r = tv.selectedRange()
        let out = m.apply(tv.string, r.location, NSMaxRange(r))
        let new = (out.text as NSString).substring(with: NSRange(location: r.location, length: r.length + (out.text as NSString).length - (tv.string as NSString).length))
        guard tv.shouldChangeText(in: r, replacementString: new) else { return false }
        tv.replaceCharacters(in: r, with: new)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: out.lo, length: out.hi - out.lo))
        return true
    }

    /// Return, Tab and ⇧Tab on a list line in the mail body, as nv does them. Anywhere else they type as usual.
    private func listKey(_ e: Press) -> Bool {
        guard e.flags.isDisjoint(with: [.command, .control, .option]),
              let tv = NSApp.keyWindow?.firstResponder as? NSTextView, !tv.isFieldEditor,
              tv.selectedRange().length == 0, !tv.hasMarkedText() else { return false }
        let caret = tv.selectedRange().location
        let edit: ListEdit.Edit?
        switch e.code {
        case 36, 76: edit = e.flags.contains(.shift) ? nil : ListEdit.newline(in: tv.string, at: caret)
        case 48: edit = ListEdit.indent(in: tv.string, at: caret, outdent: e.flags.contains(.shift))
        default: return false
        }
        guard let edit, tv.shouldChangeText(in: edit.range, replacementString: edit.text) else { return false }
        tv.replaceCharacters(in: edit.range, with: edit.text)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: edit.caret, length: 0))
        return true
    }

    /// The app, File and Edit menus. Text fields need Edit's items for undo, copy and paste from the keyboard.
    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Hide Emailer", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Emailer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: "Commands…", action: #selector(palette), keyEquivalent: "k").target = self
        file.addItem(withTitle: "Search Gmail…", action: #selector(searchGmail), keyEquivalent: "").target = self
        file.addItem(withTitle: "Sign-in Mail", action: #selector(signInMail), keyEquivalent: "l").target = self
        file.addItem(withTitle: "Open in Gmail", action: #selector(openGmail), keyEquivalent: "g").target = self
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "Keys", action: #selector(showKeys), keyEquivalent: "/").target = self
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(.separator())
        window.addItem(withTitle: "Inbox", action: #selector(showInbox), keyEquivalent: "0").target = self
        for menu in [app, file, edit, window, help] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
