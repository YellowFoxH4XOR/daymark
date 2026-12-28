import Foundation
import SwiftData

@Model
final class Interval {
    var isBreak: Bool
    var intention = ""
    var category = ""
    var notes = ""
    var budget: TimeInterval
    var startedAt: Date?
    var runningSince: Date?
    var elapsedBeforeRun: TimeInterval = 0
    var endedAt: Date?
    var timedOut = false

    init(isBreak: Bool, minutes: Int) {
        self.isBreak = isBreak
        budget = Double(minutes * 60)
    }

    var title: String {
        let cleaned = intention.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? (isBreak ? "Break" : "Focus session") : cleaned
    }

    var active: Bool { startedAt != nil && endedAt == nil }
    var paused: Bool { active && runningSince == nil }
    var countsTowardProgress: Bool { elapsedBeforeRun >= 60 }
    var deadline: Date? { runningSince?.addingTimeInterval(budget - elapsedBeforeRun) }

    func elapsed(at date: Date) -> TimeInterval {
        guard let runningSince else { return elapsedBeforeRun }
        return min(budget, elapsedBeforeRun + max(0, date.timeIntervalSince(runningSince)))
    }

    func remaining(at date: Date) -> Int {
        Int(ceil(max(0, budget - elapsed(at: date))))
    }

    func begin(at date: Date) {
        guard startedAt == nil else { return }
        startedAt = date
        runningSince = date
    }

    func togglePause(at date: Date) {
        guard active, remaining(at: date) > 0 else { return }
        if paused {
            runningSince = date
        } else {
            elapsedBeforeRun = elapsed(at: date)
            runningSince = nil
        }
    }

    func canAdjust(minutes: Int, at date: Date) -> Bool {
        let next = budget + Double(minutes * 60)
        return endedAt == nil && remaining(at: date) > 0 && next <= 24 * 3600
            && next - elapsed(at: date) >= 60
    }

    func adjust(minutes: Int, at date: Date) {
        guard canAdjust(minutes: minutes, at: date) else { return }
        budget += Double(minutes * 60)
    }

    func setRemaining(minutes: Int, at date: Date) {
        let next = elapsed(at: date) + Double(minutes * 60)
        guard endedAt == nil, minutes >= 1, next <= 24 * 3600 else { return }
        budget = next
    }

    func finish(at date: Date) {
        guard active, let startedAt else { return }
        // The clock can move back during a session.
        if let deadline, deadline <= date {
            endedAt = max(startedAt, deadline)
            timedOut = true
        } else {
            endedAt = max(startedAt, date)
        }
        elapsedBeforeRun = elapsed(at: date)
        runningSince = nil
    }
}

@Model
final class Preferences {
    var focusMinutes = 25
    var breakMinutes = 5
    var warningMinutes = 1
    var notifications = false
    var sound = true
    var blockApps = false
    var blockedApps: [String] = []
    var blockSites = false
    var allowListOnly = false
    var blockedSites = ""
    var allowedSites = ""
    var blockDuringBreaks = false
    var strict = false
    var focusOnShortcut = ""
    var focusOffShortcut = ""
    /// True while the "on" shortcut has run without its matching "off", including across restarts.
    var focusShortcutActive = false
    var longBreakMinutes = 15
    /// 0 turns long breaks off.
    var longBreakEvery = 4
    /// 0 turns the daily goal off.
    var goalMinutes = 120
    var blockWindowsJSON = ""
    var toggleHotKey = "35 6400 P"
    var finishHotKey = "3 6400 F"
    var showHotKey = "2 6400 D"
    var showCalendar = false
    var logCalendar = ""

    init() {}
}

func clockText(_ seconds: Int) -> String {
    let m = seconds / 60
    return m >= 60 ? String(format: "%d:%02d:%02d", m / 60, m % 60, seconds % 60)
                   : String(format: "%02d:%02d", m, seconds % 60)
}

func durationText(_ seconds: TimeInterval) -> String {
    let value = Int(seconds)
    if value < 60 { return "\(value)s" }
    if value < 3600 { return "\(value / 60)m" + (value % 60 == 0 ? "" : " \(value % 60)s") }
    let minutes = value % 3600 / 60
    return "\(value / 3600)h" + (minutes == 0 ? "" : " \(minutes)m")
}
