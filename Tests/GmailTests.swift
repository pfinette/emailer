import XCTest
@testable import Emailer

final class GmailTests: XCTestCase {
    func testSenderNamePrefersTheDisplayName() {
        XCTAssertEqual(senderName("\"Jane Doe\" <jane@example.com>"), "Jane Doe")
        XCTAssertEqual(senderName("Jane Doe <jane@example.com>"), "Jane Doe")
        XCTAssertEqual(senderName("<jane@example.com>"), "jane@example.com")
        XCTAssertEqual(senderName("jane@example.com"), "jane@example.com")
    }
}
