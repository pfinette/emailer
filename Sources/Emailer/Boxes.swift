import Foundation

// The inbox and the quiet group. Each is its own place, and none shows a count, so
// nothing pulls you in. bulk, newsletter and spam-ish hold new mail back until the
// next delivery.

enum Box: String, CaseIterable, Sendable {
    case inbox, starred, bulk, newsletter, spamish = "spam-ish", rescued

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .starred: "Starred"
        default: rawValue
        }
    }

    /// The key after g.
    var key: String {
        switch self {
        case .inbox: "i"
        case .starred: "s"
        case .bulk: "b"
        case .newsletter: "n"
        case .spamish: "p"
        case .rescued: "r"
        }
    }

    /// Gmail's own label. Nil for a label of Pascal's, which is found by name.
    var system: String? {
        switch self {
        case .inbox: "INBOX"
        case .starred: "STARRED"
        default: nil
        }
    }

    var gated: Bool { [.bulk, .newsletter, .spamish].contains(self) }

    /// The round Tab takes, from the inbox through the views to review and back.
    static let round: [Box] = [.inbox, .bulk, .newsletter, .spamish, .rescued]
}

/// Deliveries at 05:30, 11:00 and 16:00. A delivery happens at the first look on or after its time
/// and takes everything up to that moment, so a look at 7:10 shows mail up to 7:10 until 11:00.
enum Delivery {
    static let slots = [(5, 30), (11, 0), (16, 0)]

    /// Every slot of the day `now` falls on, earliest first.
    private static func day(_ now: Date, _ cal: Calendar, offset: Int = 0) -> [Date] {
        let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!
        return slots.compactMap { cal.date(bySettingHour: $0.0, minute: $0.1, second: 0, of: d) }
    }

    /// The latest slot at or before `now`.
    static func last(_ now: Date, _ cal: Calendar = .current) -> Date {
        day(now, cal).last { $0 <= now } ?? day(now, cal, offset: -1).last!
    }

    /// The first slot after `now`.
    static func next(_ now: Date, _ cal: Calendar = .current) -> Date {
        day(now, cal).first { $0 > now } ?? day(now, cal, offset: 1).first!
    }

    /// The cutoff after a look at `now`. A slot passed since the last delivery delivers everything up to now.
    static func cutoff(_ old: Date?, now: Date, _ cal: Calendar = .current) -> Date {
        guard let old, old >= last(now, cal) else { return now }
        return old
    }
}
