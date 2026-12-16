import XCTest
@testable import EmailerMini

final class SavedTests: XCTestCase {
    /// A state file from before `seen`, or from 0.7 with its `rows`, still loads, so an update keeps the schedule.
    func testOldStateFilesStillLoad() throws {
        let old = #"{"last": 1795890457, "every": 90, "early_day": "2026-11-28", "early": 2}"#
        let s = try JSONDecoder().decode(Saved.self, from: Data(old.utf8))
        XCTAssertEqual(s.every, 90)
        XCTAssertNil(s.seen)
        let v07 = #"{"last": 1, "every": 60, "early_day": "", "early": 0, "seen": ["a"], "rows": [{"id": "a"}]}"#
        XCTAssertNil(try JSONDecoder().decode(Saved.self, from: Data(v07.utf8)).waiting)
    }

    func testRoundsAddOnlyNewMailToWhatWaits() {
        XCTAssertEqual(landed(waiting: [], listed: ["a", "b"], seen: []), ["a", "b"])
        // The overlap lists a again; it counted last round.
        XCTAssertEqual(landed(waiting: ["b"], listed: ["c", "a"], seen: ["a"]), ["b", "c"])
        XCTAssertEqual(landed(waiting: ["b"], listed: ["b"], seen: []), ["b"])
    }
}
