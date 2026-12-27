import Foundation

/// A weekly time range. When `end` isn't after `start`, the range runs past midnight and belongs to the day it starts.
struct BlockWindow: Codable, Equatable, Identifiable {
    var id = UUID()
    var days: Set<Int> = [2, 3, 4, 5, 6]
    var start = 9 * 60
    var end = 12 * 60
    var enabled = true

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard enabled, let today = parts.weekday, let hour = parts.hour, let minutes = parts.minute else { return false }
        let minute = hour * 60 + minutes
        if start < end { return days.contains(today) && (start..<end).contains(minute) }
        let yesterday = (today + 5) % 7 + 1
        return (days.contains(today) && minute >= start) || (days.contains(yesterday) && minute < end)
    }

    /// The next moment any window could open or close.
    static func nextChange(_ windows: [BlockWindow], after date: Date, calendar: Calendar = .current) -> Date? {
        windows.filter(\.enabled).flatMap { [$0.start, $0.end] }.compactMap { minute in
            calendar.nextDate(after: date, matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
                              matchingPolicy: .nextTime)
        }.min()
    }
}

extension Preferences {
    var blockWindows: [BlockWindow] {
        get { (try? JSONDecoder().decode([BlockWindow].self, from: Data(blockWindowsJSON.utf8))) ?? [] }
        set { blockWindowsJSON = (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    }
}
