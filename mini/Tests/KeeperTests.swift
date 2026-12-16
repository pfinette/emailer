import AppKit
import XCTest
@testable import EmailerMini

@MainActor
final class KeeperTests: XCTestCase {
    func testWindowHidesWhenIdleAndReturnsToItsSpot() {
        let screen = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let big = NSRect(x: screen.minX + 100, y: screen.minY + 100, width: 560, height: 520)
        w.setFrame(big, display: false)
        let k = Keeper(window: w)

        // Launch with an empty round: no window.
        k.apply(idle: true, activate: false)
        XCTAssertFalse(w.isVisible)

        // Mail lands.
        k.apply(idle: false, activate: false)
        XCTAssertTrue(w.isVisible)
        XCTAssertEqual(w.frame, big)

        // The user moves the window and triages everything. The next round opens it where it was.
        let moved = big.offsetBy(dx: 40, dy: -30)
        w.setFrame(moved, display: false)
        k.apply(idle: true, activate: false)
        XCTAssertFalse(w.isVisible)
        k.apply(idle: false, activate: false)
        XCTAssertEqual(w.frame, moved)
    }
}
