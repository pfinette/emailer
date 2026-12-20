import AppKit
import ServiceManagement
import Combine
import SwiftUI

// Emailer Mini: Gmail checked on a schedule. Emailer Mini is a paper plane in the menu bar that dots
// when new mail arrived. A click on the dot opens Emailer on the inbox.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    private let carrier = Carrier()
    private var window: NSWindow!
    private var keeper: Keeper!
    private var watch: AnyCancellable?
    private var status: NSStatusItem!
    /// The menu's first line: the next delivery, or an error.
    private var headline: NSMenuItem!
    private var menu: NSMenu!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // EMAILER_MINI_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["EMAILER_MINI_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        installMenu()
        installStatus()

        // Emailer Mini starts with the Mac. It asks once, so switching it off in System Settings sticks.
        if !carrier.demo, !UserDefaults.standard.bool(forKey: "loginItem"), (try? SMAppService.mainApp.register()) != nil {
            UserDefaults.standard.set(true, forKey: "loginItem")
        }

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Keeper.big),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Emailer Mini"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.bodyNS
        window.contentMinSize = Keeper.bigMin
        window.delegate = self
        window.collectionBehavior = .moveToActiveSpace
        let host = NSHostingView(rootView: RootView(c: carrier))
        host.sizingOptions = []
        window.contentView = host

        window.center()
        keeper = Keeper(window: window)
        // The sink runs before the change lands, so read it next turn.
        watch = carrier.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.keeper.apply(idle: self.carrier.phase == .ready, activate: true)
                self.syncStatus()
            }
        }
        keeper.apply(idle: carrier.phase == .ready, activate: true)
        syncStatus()
    }

    /// Before Emailer Mini is signed in there is nothing to go back to, so closing quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if carrier.phase != .ready { NSApp.terminate(nil) }
        return false
    }

    /// The plane dots while new mail waits and dims while Gmail can't be reached.
    /// While it dots, a click opens Emailer and a right-click or ⌃-click shows the menu.
    private func syncStatus() {
        status.button?.image = carrier.waiting ? MenuPlane.waiting : MenuPlane.plain
        status.menu = carrier.waiting ? nil : menu
        status.button?.appearsDisabled = carrier.error != nil
    }

    /// Emailer Mini has no menu bar of its own, so this menu exists for its key equivalents.
    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Hide Emailer Mini", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Emailer Mini", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for menu in [app, file] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
    }

    /// Click the plane for a menu, or for Emailer while it dots.
    private func installStatus() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // A saved name lets macOS keep the icon where it was dragged, across launches and reinstalls.
        status.autosaveName = "emailermini"
        status.button?.setAccessibilityLabel("Emailer Mini")
        status.button?.target = self
        status.button?.action = #selector(clicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Open Emailer", action: #selector(openEmailer), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "").target = self
        menu.addItem(.separator())
        headline = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        let every = NSMenu()
        for n in Schedule.choices {
            let item = every.addItem(withTitle: "\(n) Minutes", action: #selector(setEvery(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
        }
        menu.addItem(withTitle: "Deliver Every", action: nil, keyEquivalent: "").submenu = every
        menu.addItem(withTitle: "Quit Emailer Mini", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        status.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        headline.title = switch true {
        case carrier.phase != .ready: "Not signed in"
        case carrier.error != nil: firstLine(carrier.error!)
        case carrier.earlyToday > 0: "Next delivery \(clock(carrier.next)), \(carrier.earlyToday) fetched early today"
        default: "Next delivery \(clock(carrier.next))"
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setEvery(_:)): item.state = item.tag == carrier.saved.every ? .on : .off
        case #selector(fetchNow): return carrier.phase == .ready
        default: break
        }
        return true
    }

    @objc private func setEvery(_ item: NSMenuItem) { carrier.setEvery(item.tag) }
    @objc private func fetchNow() { carrier.fetchNow() }
    @objc private func openEmailer() { carrier.handOff() }

    /// Reached only while the plane dots, since the menu takes clicks otherwise.
    @objc private func clicked() {
        let e = NSApp.currentEvent
        guard e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true else { return openEmailer() }
        status.menu = menu
        status.button?.performClick(nil)
        syncStatus()
    }
}

/// Shows the window while a sign-in needs it, and hides it otherwise.
@MainActor
final class Keeper {
    static let big = NSSize(width: 640, height: 540)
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
            // A menu bar click doesn't activate Emailer Mini, so force it.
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
