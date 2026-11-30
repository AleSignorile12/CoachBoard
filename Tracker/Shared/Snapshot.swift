import Foundation

// This file is copied as-is into TrackerWidget/Snapshot.swift: keep the two the same.

/// What the widgets show, saved by the app into the shared App Group whenever kids, payments or training days
/// change. The widgets can't open the app's database, so they read this small summary instead.
nonisolated struct WidgetSnapshot: Codable, Equatable {
    struct Birthday: Codable, Equatable {
        var name: String
        var birthDate: Date
    }

    var birthdays: [Birthday] = []
    /// Month of the payment numbers (yyyymm) and its name in the app's language.
    var month: Int = 0
    var monthTitle: String = ""
    var paid: Int = 0
    var total: Int = 0
    /// First names of the kids who haven't paid this month, A–Z.
    var unpaid: [String] = []
    /// Training weekdays (Sunday = 1).
    var trainingWeekdays: [Int] = []

    static let appGroup = "group.com.alessandrosignorile.Tracker"

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "widget-snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Writes the snapshot; returns true when it changed (so the widgets only reload when needed).
    @discardableResult
    func save() -> Bool {
        guard let url = Self.fileURL, Self.load() != self, let data = try? JSONEncoder().encode(self) else { return false }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    // MARK: Dates the widgets need

    /// Next time each kid has a birthday, soonest first (today counts as next).
    func upcomingBirthdays(from now: Date, calendar: Calendar = BirthDate.calendar) -> [(name: String, date: Date, age: Int)] {
        birthdays.map { birthday in
            let next = BirthDate.next(born: birthday.birthDate, from: now, calendar: calendar)
            return (birthday.name, next, BirthDate.age(born: birthday.birthDate, on: next, calendar: calendar))
        }
        .sorted { $0.date < $1.date }
    }

    /// The next training day from today (today included), or nil when no days are set.
    func nextPractice(from now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        return (0..<7).lazy
            .compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .first { trainingWeekdays.contains(calendar.component(.weekday, from: $0)) }
    }
}

/// The one place ages and birthdays are worked out, for the app, the reminders and the widgets. Only the calendar
/// day counts: a saved birth date also carries a time of day, and counting it made ages one year short.
nonisolated enum BirthDate {
    /// Gregorian whatever calendar the device uses, so years can be subtracted.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Midnight of the birthday in that year (29 February counts on 28 February in non-leap years).
    static func birthday(born: Date, inYear year: Int, calendar: Calendar = BirthDate.calendar) -> Date {
        var parts = calendar.dateComponents([.month, .day], from: born)
        let leapYear = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        if parts.month == 2 && parts.day == 29 && !leapYear { parts.day = 28 }
        parts.year = year
        return calendar.startOfDay(for: calendar.date(from: parts) ?? born)
    }

    /// Age on a given day. Goes up on the birthday itself.
    static func age(born: Date, on date: Date, calendar: Calendar = BirthDate.calendar) -> Int {
        let year = calendar.component(.year, from: date)
        let reached = calendar.startOfDay(for: date) >= birthday(born: born, inYear: year, calendar: calendar)
        return year - calendar.component(.year, from: born) - (reached ? 0 : 1)
    }

    static func isBirthday(born: Date, on date: Date, calendar: Calendar = BirthDate.calendar) -> Bool {
        let year = calendar.component(.year, from: date)
        return calendar.isDate(date, inSameDayAs: birthday(born: born, inYear: year, calendar: calendar))
    }

    /// Midnight of the next birthday from that day on (that day counts).
    static func next(born: Date, from date: Date, calendar: Calendar = BirthDate.calendar) -> Date {
        let year = calendar.component(.year, from: date)
        let thisYear = birthday(born: born, inYear: year, calendar: calendar)
        return thisYear >= calendar.startOfDay(for: date) ? thisYear : birthday(born: born, inYear: year + 1, calendar: calendar)
    }

    /// How a birth date is saved: at noon, so a trip to another time zone doesn't move it to the day before or after.
    static func noon(_ date: Date, calendar: Calendar = BirthDate.calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }

    /// Where the date picker starts before anything is picked.
    static func yearsAgo(_ years: Int) -> Date {
        noon(calendar.date(byAdding: .year, value: -years, to: .now) ?? .now)
    }
}
