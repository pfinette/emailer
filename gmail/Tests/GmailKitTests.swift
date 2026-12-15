import XCTest
@testable import GmailKit

final class GmailKitTests: XCTestCase {
    func testEncodeEscapesFormAndUrlSpecials() {
        XCTAssertEqual(encode("jane+news@example.com"), "jane%2Bnews%40example.com")
        XCTAssertEqual(encode("4/0Ab cd"), "4%2F0Ab%20cd")
        XCTAssertEqual(encode("a-b_c.d~e"), "a-b_c.d~e")
    }
}
