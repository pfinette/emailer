import XCTest
@testable import Telex

final class GmailTests: XCTestCase {
    func testSenderNamePrefersTheDisplayName() {
        XCTAssertEqual(senderName("\"Jane Doe\" <jane@example.com>"), "Jane Doe")
        XCTAssertEqual(senderName("Jane Doe <jane@example.com>"), "Jane Doe")
        XCTAssertEqual(senderName("<jane@example.com>"), "jane@example.com")
        XCTAssertEqual(senderName("jane@example.com"), "jane@example.com")
    }

    func testEncodeEscapesFormAndUrlSpecials() {
        XCTAssertEqual(encode("jane+news@example.com"), "jane%2Bnews%40example.com")
        XCTAssertEqual(encode("4/0Ab cd"), "4%2F0Ab%20cd")
        XCTAssertEqual(encode("a-b_c.d~e"), "a-b_c.d~e")
    }
}
