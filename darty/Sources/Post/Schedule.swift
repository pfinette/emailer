import Foundation

// When rounds land. Slots sit on a grid of `every` minutes counted from local
// midnight on the wall clock, so 60 lands on the hour and 120 on even hours.

enum Schedule {
    /// The intervals the EVERY switch offers. Each divides a day evenly.
    static let choices = [60, 90, 120]

    /// The first slot strictly after `t`.
    static func nextSlot(after t: Date, every: Int, calendar: Calendar = .current) -> Date {
        let every = max(every, 1)
        let c = calendar.dateComponents([.hour, .minute], from: t)
        let slot = ((c.hour! * 60 + c.minute!) / every + 1) * every
        let midnight = calendar.startOfDay(for: t)
        if slot >= 24 * 60 {
            return calendar.date(byAdding: .day, value: 1, to: midnight)!
        }
        return calendar.date(bySettingHour: slot / 60, minute: slot % 60, second: 0, of: midnight)!
    }

    /// True once the slot after the last round has passed, even if the Mac slept through it.
    static func due(last: Date, now: Date, every: Int, calendar: Calendar = .current) -> Bool {
        now >= nextSlot(after: last, every: every, calendar: calendar)
    }
}
