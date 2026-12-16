import XCTest
@testable import EmailerMini

final class ScheduleTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }

    private func at(_ s: String) -> Date {
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: s)!
    }

    func testHourlyLandsOnTheHour() {
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 09:59:59"), every: 60, calendar: cal), at("2026-11-28 10:00:00"))
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 10:00:00"), every: 60, calendar: cal), at("2026-11-28 11:00:00"))
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 10:20:30"), every: 60, calendar: cal), at("2026-11-28 11:00:00"))
    }

    func testLongerIntervalsKeepTheirGrid() {
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 10:31:00"), every: 90, calendar: cal), at("2026-11-28 12:00:00"))
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 10:29:00"), every: 90, calendar: cal), at("2026-11-28 10:30:00"))
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-28 23:30:00"), every: 120, calendar: cal), at("2026-11-29 00:00:00"))
    }

    func testDueAfterTheSlotPassesEvenIfAsleep() {
        let last = at("2026-11-28 10:00:00")
        XCTAssertFalse(Schedule.due(last: last, now: at("2026-11-28 10:59:59"), every: 60, calendar: cal))
        XCTAssertTrue(Schedule.due(last: last, now: at("2026-11-28 11:00:00"), every: 60, calendar: cal))
        XCTAssertTrue(Schedule.due(last: last, now: at("2026-11-28 14:37:00"), every: 60, calendar: cal))
    }

    func testWallClockAcrossDaylightSaving() {
        // 2026-11-01 01:00 happens twice in Denver. The next hourly slot is still 02:00 on the wall.
        XCTAssertEqual(Schedule.nextSlot(after: at("2026-11-01 01:30:00"), every: 60, calendar: cal), at("2026-11-01 02:00:00"))
    }
}
