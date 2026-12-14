import AppKit
import SwiftUI

// Telex: Gmail triage, one key per action. Post says when mail has come;
// Telex is where it gets read, answered, archived or trashed.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let desk = Desk()
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // TELEX_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["TELEX_APPEARANCE"] {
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
        window.title = "Telex"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.bodyNS
        // Wide enough for the reader's keys on one line.
        window.contentMinSize = NSSize(width: 600, height: 400)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("main")
        let host = NSHostingView(rootView: RootView(d: desk))
        host.sizingOptions = []
        window.contentView = host
        if !window.setFrameUsingName("main") { window.center() }
        // A demo run for screenshots leaves the keyboard where it is.
        if desk.demo { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil); NSApp.activate() }

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Press(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
        desk.demoStart()
    }

    /// The Dock icon or opening Telex again brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private struct Press: Sendable {
        let code: UInt16
        let chars: String
        let flags: NSEvent.ModifierFlags
        let repeats: Bool
    }

    /// Gmail's keys. In a reply only esc, ⌘↵ and the three marks are Telex's; every other key is typing.
    /// Moves repeat while held; actions don't, so a held E archives one thread, not twenty.
    private func key(_ e: Press) -> Bool {
        let d = desk
        let cmd = e.flags.contains(.command)
        guard NSApp.keyWindow === window, d.phase == .ready else { return false }
        if d.mode == .reply, let r = d.reply {
            switch (e.code, e.chars, cmd) {
            case (53, _, _): d.discard(r)
            case (36, _, true), (76, _, true): d.send(r)
            case (_, "b", true): r.format(.bold)
            case (_, "i", true): r.format(.italic)
            case (_, "k", true): r.format(.link)
            default: return false
            }
            return true
        }
        guard e.flags.isDisjoint(with: [.command, .control, .option]) else { return false }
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
        case (_, "e"): d.act(.archive)
        case (_, "#"): d.act(.trash)
        case (_, "s"): d.act(.star)
        case (_, "U"): d.act(.unread)
        case (_, "z"): d.undo()
        case (_, "r"): d.open(); d.startReply(all: false)
        case (_, "a"): d.open(); d.startReply(all: true)
        case (_, ";"): d.expandAll()
        case (_, "i"): d.toggleImages()
        default: return false
        }
        return true
    }

    /// The app, File and Edit menus. Text fields need Edit's items for undo, copy and paste from the keyboard.
    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Hide Telex", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Telex", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        for menu in [app, file, edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
        NSApp.windowsMenu = window
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
