import Foundation
import UserNotifications

/// Birthday notifications: a week before and 2 days before (10:00), then on the day at 00:00, 09:00 and 13:00.
/// shortcut: iOS keeps at most 64 pending notifications per app, so only the soonest 60 are scheduled and the
/// list is rebuilt whenever the app opens or a kid changes. Upgrade to a push server if you ever need more.
enum BirthdayReminders {
    struct Person: Hashable {
        /// Notifications use the first name only.
        let firstName: String
        let birthDate: Date
    }

    struct Reminder {
        let date: Date
        let title: String
        let body: String
    }

    private static let prefix = "birthday-"

    static func reschedule(_ people: [Person]) async {
        // Debounce: typing a name changes `people` on every keystroke.
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }

        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard !people.isEmpty,
              (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

        let now = Date.now
        let soonest = people.flatMap { upcoming(for: $0, after: now) }.sorted { $0.date < $1.date }.prefix(60)
        for reminder in soonest {
            guard !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            let request = UNNotificationRequest(identifier: prefix + UUID().uuidString, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            try? await center.add(request)
        }
    }

    /// Reminders for the next two birthdays that are still in the future.
    static func upcoming(for person: Person, after now: Date, calendar: Calendar = BirthDate.calendar) -> [Reminder] {
        var from = now
        var result: [Reminder] = []
        for _ in 0..<2 {
            let birthday = BirthDate.next(born: person.birthDate, from: from, calendar: calendar)
            from = calendar.date(byAdding: .day, value: 1, to: birthday) ?? birthday.addingTimeInterval(86_400)
            let age = BirthDate.age(born: person.birthDate, on: birthday, calendar: calendar)
            let day = birthday.formatted(.dateTime.weekday(.wide).day().month(.wide))
            let name = person.firstName
            func at(_ daysBefore: Int, _ hour: Int) -> Date {
                let date = calendar.date(byAdding: .day, value: -daysBefore, to: birthday) ?? birthday
                return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date) ?? date
            }
            result += [
                Reminder(date: at(7, 10), title: String(localized: "🎂 \(name)'s birthday in one week"),
                         body: String(localized: "\(name) turns \(age) on \(day).")),
                Reminder(date: at(2, 10), title: String(localized: "🎂 \(name)'s birthday in 2 days"),
                         body: String(localized: "\(name) turns \(age) on \(day).")),
                Reminder(date: at(0, 0), title: String(localized: "🎂 Today is \(name)'s birthday!"),
                         body: String(localized: "\(name) turns \(age) today.")),
                Reminder(date: at(0, 9), title: String(localized: "🎂 \(name) turns \(age) today"),
                         body: String(localized: "Don't forget to wish \(name) a happy birthday!")),
                Reminder(date: at(0, 13), title: String(localized: "🎂 Birthday reminder"),
                         body: String(localized: "\(name) turns \(age) today 🎉")),
            ]
        }
        return result.filter { $0.date > now }
    }
}
