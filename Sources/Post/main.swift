import AppKit
import Combine
import SwiftUI

// Post: Gmail delivered on a schedule. Between rounds the window gives way to
// a posthorn in the menu bar. A round lists sender and subject; each message
// is read, replied to, archived, trashed, opened in Gmail, or kept unread.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    private let carrier = Carrier()
    private var window: NSWindow!
    private var composer: NSWindow!
    private var keeper: Keeper!
    private var watch: AnyCancellable?
    private var status: NSStatusItem!
    /// The menu's first line: the next delivery, a waiting round, or an error.
    private var headline: NSMenuItem!
    private var menu: NSMenu!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // POST_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["POST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        installMenu()
        installStatus()
        Mailroom.warm()

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Keeper.big),
            // No minimize: the menu bar icon is Post's minimized state, and a minimized window would hide a round.
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Post"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.bodyNS
        window.contentMinSize = Keeper.bigMin
        window.delegate = self
        // A round that lands while you're on another Space opens on the one you're looking at.
        window.collectionBehavior = .moveToActiveSpace
        let host = NSHostingView(rootView: RootView(c: carrier))
        host.sizingOptions = []
        window.contentView = host

        // About 72 characters of 15 pt text per line.
        composer = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 540, height: 420)),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        composer.title = "New mail"
        composer.titleVisibility = .hidden
        composer.titlebarAppearsTransparent = true
        composer.isMovableByWindowBackground = true
        composer.backgroundColor = Theme.bodyNS
        // Wide enough for an error between Close and Send.
        composer.contentMinSize = NSSize(width: 500, height: 300)
        composer.isReleasedWhenClosed = false
        composer.delegate = self
        composer.collectionBehavior = .moveToActiveSpace
        // Post has no Dock icon or ⌘-Tab entry, so a buried draft would be hard to find. It floats instead.
        composer.level = .floating
        let draft = NSHostingView(rootView: ComposeView(c: carrier))
        draft.sizingOptions = []
        composer.contentView = draft

        window.center()
        keeper = Keeper(window: window)
        // The sink runs before the change lands, so read it next turn.
        watch = carrier.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.keeper.apply(idle: self.carrier.idle, activate: self.carrier.peek)
                self.syncComposer()
                self.syncStatus()
            }
        }
        keeper.apply(idle: carrier.idle, activate: true)
        syncComposer()
        syncStatus()
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.carrier.peek = false }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Press(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
    }

    /// Closing the main window keeps what is left of the round, unread in the inbox, and goes back to the menu bar.
    /// Before Post is signed in there is nothing to go back to, so closing quits. A draft with text asks for a second try.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === composer {
            carrier.discard(carrier.compose)
            return false
        }
        guard carrier.phase == .ready else {
            NSApp.terminate(nil)
            return false
        }
        if let d = carrier.reply, !d.mayDiscard() { return false }
        carrier.keepAll()
        carrier.peek = false
        return false
    }

    /// Opening Post again from Finder or Spotlight opens the full window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        carrier.peek = true
        return true
    }

    /// New mail opens where the main window does: centered across, a little above the middle.
    private func syncComposer() {
        if carrier.composing == composer.isVisible { return }
        guard carrier.composing else { return composer.orderOut(nil) }
        composer.center()
        NSApp.activate(ignoringOtherApps: true)
        composer.makeKeyAndOrderFront(nil)
    }

    /// The posthorn dots while a round waits and dims while Gmail can't be reached.
    /// While it dots, a click opens Post instead of the menu.
    private func syncStatus() {
        status.button?.image = carrier.rows.isEmpty ? MenuHorn.plain : MenuHorn.waiting
        status.menu = carrier.rows.isEmpty ? menu : nil
        status.button?.appearsDisabled = carrier.error != nil
    }

    private struct Press: Sendable {
        let code: UInt16
        let chars: String
        let flags: NSEvent.ModifierFlags
        let repeats: Bool
    }

    /// The draft that has the keyboard, if any.
    private var draft: Draft? {
        if NSApp.keyWindow === composer { return carrier.compose }
        if NSApp.keyWindow === window, carrier.mode == .reply { return carrier.reply }
        return nil
    }

    /// In a draft only esc, ⌘↵ and the three marks are Post's; every other key is typing.
    /// Elsewhere the triage keys. Moves repeat while held; actions don't, so a held ↵ reads one message, not twenty.
    private func key(_ e: Press) -> Bool {
        let c = carrier
        let cmd = e.flags.contains(.command)
        if let d = draft {
            switch (e.code, e.chars, cmd) {
            case (53, _, _): c.discard(d)
            case (36, _, true), (76, _, true): c.send(d)
            case (_, "b", true): d.format(.bold)
            case (_, "i", true): d.format(.italic)
            case (_, "k", true): d.format(.link)
            default: return false
            }
            return true
        }
        guard NSApp.keyWindow === window, c.phase == .ready, !c.rows.isEmpty,
              e.flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch (e.code, e.chars) {
        case (125, _), (_, "j"): c.move(1)
        case (126, _), (_, "k"): c.move(-1)
        case _ where e.repeats: return false
        case (53, _) where c.mode == .read: c.mode = .list
        case (36, _) where c.mode == .list, (76, _) where c.mode == .list: c.read()
        case (_, "r") where c.mode == .read: c.startReply()
        case (_, "g"): c.act(c.sel, .open)
        case (49, _): c.act(c.sel, .keep)
        case (_, "e"): c.act(c.sel, .archive)
        case (51, _), (117, _), (_, "d"): c.act(c.sel, .trash)
        default: return false
        }
        return true
    }

    /// Post has no menu bar of its own, so this menu exists for its key equivalents.
    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Hide Post", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Post", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Mail", action: #selector(newMail), keyEquivalent: "n").target = self
        file.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Sign-in Code", action: #selector(signInMail), keyEquivalent: "l").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // Text fields need these for undo, copy and paste to work from the keyboard.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for menu in [app, file, edit] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
    }

    /// Click the posthorn for a menu, or for the round while one waits. The menu shows the next delivery time only when asked, near the bottom.
    private func installStatus() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // A saved name lets macOS keep the icon where it was dragged, across launches and reinstalls.
        status.autosaveName = "post"
        status.button?.setAccessibilityLabel("Post")
        status.button?.target = self
        status.button?.action = #selector(openPost)
        menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "New Mail", action: #selector(newMail), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Post", action: #selector(openPost), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Sign-in Code", action: #selector(signInMail), keyEquivalent: "").target = self
        menu.addItem(.separator())
        headline = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        let every = NSMenu()
        for n in Schedule.choices {
            let item = every.addItem(withTitle: "\(n) Minutes", action: #selector(setEvery(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
        }
        menu.addItem(withTitle: "Deliver Every", action: nil, keyEquivalent: "").submenu = every
        menu.addItem(withTitle: "Quit Post", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        status.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        headline.title = switch true {
        case carrier.phase != .ready: "Not signed in"
        case carrier.error != nil: firstLine(carrier.error!)
        case !carrier.rows.isEmpty: "A round is waiting"
        default: "Next delivery \(clock(carrier.next))"
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setEvery(_:)): item.state = item.tag == carrier.saved.every ? .on : .off
        case #selector(newMail), #selector(fetchNow), #selector(signInMail): return carrier.phase == .ready
        default: break
        }
        return true
    }

    @objc private func setEvery(_ item: NSMenuItem) { carrier.setEvery(item.tag) }
    @objc private func fetchNow() { carrier.fetchNow() }
    @objc private func signInMail() { carrier.signInMail() }

    /// A New mail window already open, perhaps under other windows, comes back to the front.
    @objc private func newMail() {
        guard composer.isVisible else { return carrier.newMail() }
        NSApp.activate(ignoringOtherApps: true)
        composer.makeKeyAndOrderFront(nil)
    }

    /// Also brings back a waiting round that other windows have covered.
    @objc private func openPost() {
        carrier.peek = true
        guard window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Shows the window while a round, a reply or a sign-in needs it, and hides it otherwise.
@MainActor
final class Keeper {
    static let big = NSSize(width: 640, height: 540)
    /// Wide enough for the reader's six key hints on one line.
    static let bigMin = NSSize(width: 540, height: 320)

    private let window: NSWindow
    /// Nil until the first call, so launch always settles the window.
    private var wasIdle: Bool?

    init(window: NSWindow) {
        self.window = window
    }

    func apply(idle: Bool, activate: Bool) {
        guard idle != wasIdle else { return }
        wasIdle = idle
        if idle {
            window.orderOut(nil)
        } else if activate {
            // A menu bar click doesn't activate Post, so force it.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            // Mail landed. Show it without taking focus, so typing elsewhere can't trigger triage keys.
            window.orderFrontRegardless()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
