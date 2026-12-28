import AppKit
import SwiftData
import SwiftUI

enum Page: String, CaseIterable {
    case timer = "Timer", blocking = "Blocking", stats = "Stats", history = "History", settings = "Settings"
    var icon: String {
        switch self {
        case .timer: "timer"
        case .blocking: "hand.raised"
        case .stats: "chart.bar"
        case .history: "clock.arrow.circlepath"
        case .settings: "slider.horizontal.3"
        }
    }
}

enum DayError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case alreadyRunning, nothingRunning, strict(seconds: Int), storage, notBackup, newerBackup, calendarMissing

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .alreadyRunning: "An interval is already running."
        case .nothingRunning: "Nothing is running."
        case .strict(let seconds): "Strict mode is on. You can end early in \(seconds) seconds."
        case .storage: "Daymark couldn’t save the interval."
        case .notBackup: "This file isn’t a Daymark backup, or it’s damaged. Nothing was changed."
        case .newerBackup: "This backup was made by a newer version of Daymark. Nothing was changed."
        case .calendarMissing: "The calendar you chose no longer exists. Choose another in Settings."
        }
    }
    var errorDescription: String? { String(localized: localizedStringResource) }
}

@MainActor @Observable
final class DayStore {
    static let exitDelay: TimeInterval = 60
    static let exitWindow: TimeInterval = 60
    static let snoozeLength: TimeInterval = 180

    private let context: ModelContext
    private let alerts: Alerts?
    let enforcer: Enforcer?
    let calendar: CalendarService?
    private(set) var item: Interval
    private(set) var now: Date
    let preferences: Preferences
    var page: Page = .timer
    var errorMessage: String?
    var requestingPermission = false
    private(set) var message: String?
    private(set) var policy: BlockPolicy?
    private(set) var snoozedUntil: Date?
    /// Whether a blocking schedule covers the current time.
    private(set) var scheduled = false
    /// Whether the break being prepared is the longer one.
    private(set) var longBreak = false
    /// When strict mode will allow an early exit. The permission lapses after `exitWindow`.
    private(set) var exitAt: Date?
    /// Whether sleep, not the user, paused the current focus session.
    private var sleepPaused = false
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var scheduleTimer: Timer?

    init(context: ModelContext, alerts: Alerts? = nil, enforcer: Enforcer? = nil, calendar: CalendarService? = nil,
         at date: Date = .now) throws {
        self.context = context
        self.alerts = alerts
        self.enforcer = enforcer
        self.calendar = calendar
        now = date
        let existing = try context.fetch(FetchDescriptor<Preferences>()).first
        let settings = existing ?? Preferences()
        preferences = settings
        if existing == nil { context.insert(settings) }
        var query = FetchDescriptor<Interval>(predicate: #Predicate { $0.endedAt == nil })
        query.fetchLimit = 1
        item = try context.fetch(query).first ?? Interval(isBreak: false, minutes: settings.focusMinutes)
        try context.save()
        if !refresh(at: date) { schedule(at: date) }
    }

    var remaining: Int { item.remaining(at: now) }
    var phase: String { item.isBreak ? "Break" : "Focus" }
    var primaryTitle: String {
        if item.active { return item.paused ? "Resume" : "Pause" }
        return item.isBreak ? "Start break" : "Start focus"
    }

    // MARK: Strict mode

    var strictActive: Bool { item.active && !item.isBreak && preferences.strict }
    var exitUnlocked: Bool { exitAt.map { $0 <= now } ?? false }
    var blockingLocked: Bool { strictActive && !exitUnlocked }

    /// Returns whether the interval may end now. In strict mode the first call starts the countdown instead.
    @discardableResult
    func requestExit(at date: Date = .now) -> Bool {
        refresh(at: date)
        guard blockingLocked else { return true }
        if exitAt == nil {
            exitAt = date.addingTimeInterval(Self.exitDelay)
            startTicking()
        }
        return false
    }

    func cancelExit() { exitAt = nil }

    // MARK: Blocking

    var focusing: Bool { item.active && !item.isBreak && (!item.paused || sleepPaused || preferences.strict) }

    private func currentPolicy() -> BlockPolicy? {
        let onBreak = item.active && item.isBreak && !item.paused
        guard focusing || (onBreak ? preferences.blockDuringBreaks : scheduled), snoozedUntil == nil else { return nil }
        var result = BlockPolicy()
        if preferences.blockApps { result.apps = Set(preferences.blockedApps) }
        if preferences.blockSites {
            let rules = SiteRules(preferences.allowListOnly ? preferences.allowedSites : preferences.blockedSites,
                                  allowOnly: preferences.allowListOnly)
            if !rules.rules.isEmpty { result.sites = rules }
        }
        return result == BlockPolicy() ? nil : result
    }

    private func syncBlocking(at date: Date) {
        let windows = preferences.blockWindows
        scheduled = windows.contains { $0.contains(date) }
        if strictActive { snoozedUntil = nil }
        policy = currentPolicy()
        guard let enforcer else { return }
        enforcer.apply(policy)
        scheduleTimer?.invalidate()
        scheduleTimer = BlockWindow.nextChange(windows, after: date).map { change in
            let timer = Timer(fire: change, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.clockChanged() }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
        if focusing, !preferences.focusShortcutActive, !preferences.focusOnShortcut.isEmpty {
            setFocusShortcut(true)
        } else if !focusing, preferences.focusShortcutActive {
            setFocusShortcut(false)
        }
    }

    /// Call when the clock or time zone moves, since timers may have missed a change.
    func clockChanged(at date: Date = .now) {
        refresh(at: date)
        syncBlocking(at: date)
    }

    /// Focus time stops while the Mac sleeps. Blocking stays as it was.
    func willSleep(at date: Date = .now) {
        if pauseFocus(at: date) { sleepPaused = true }
    }

    func didWake(at date: Date = .now) {
        if sleepPaused {
            sleepPaused = false
            if item.paused {
                item.togglePause(at: date)
                save()
            }
        }
        refresh(at: date)
        schedule(at: date)
    }

    /// Returns whether a running focus session was paused.
    private func pauseFocus(at date: Date) -> Bool {
        guard !refresh(at: date), !item.isBreak, item.deadline != nil else { return false }
        item.togglePause(at: date)
        save()
        // A failed save may or may not undo the pause in memory.
        guard item.paused else { return false }
        alerts?.cancel()
        return true
    }

    private func setFocusShortcut(_ on: Bool) {
        preferences.focusShortcutActive = on
        save()
        let name = on ? preferences.focusOnShortcut : preferences.focusOffShortcut
        guard !name.isEmpty else { return }
        Task {
            do { _ = try await Command.run("/usr/bin/shortcuts", ["run", name]) }
            catch { errorMessage = "Couldn’t run the “\(name)” shortcut. \(error.localizedDescription)" }
        }
    }

    func snooze(at date: Date = .now) {
        guard policy != nil, !strictActive else { return }
        snoozedUntil = date.addingTimeInterval(Self.snoozeLength)
        syncBlocking(at: date)
        startTicking()
    }

    /// Pauses a running focus session, since nothing enforces it once the app is gone. Breaks keep counting.
    func prepareToQuit(at date: Date = .now) {
        // Completing an expired session clears this, but its "off" shortcut wouldn't run before the app exits.
        let shortcutActive = preferences.focusShortcutActive
        _ = pauseFocus(at: date)
        enforcer?.apply(nil)
        guard shortcutActive else { save(); return }
        preferences.focusShortcutActive = false
        save()
        guard !preferences.focusOffShortcut.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/shortcuts")
        process.arguments = ["run", preferences.focusOffShortcut]
        try? process.run()
    }

    // MARK: Storage and settings

    @discardableResult
    func save() -> Bool {
        do {
            if context.hasChanges { try context.save() }
            return true
        } catch {
            context.rollback()
            errorMessage = "Couldn’t save your changes. \(error.localizedDescription)"
            return false
        }
    }

    func selectBreak(_ isBreak: Bool, at date: Date = .now) {
        guard !item.active, isBreak != item.isBreak else { return }
        item.isBreak = isBreak
        item.budget = Double(defaultMinutes(isBreak: isBreak, at: date) * 60)
        message = nil
    }

    private func finishedToday(at date: Date) -> [Interval] {
        let day = Calendar.current.startOfDay(for: date)
        let query = FetchDescriptor<Interval>(predicate: #Predicate { $0.endedAt.flatMap { $0 >= day } == true },
                                              sortBy: [SortDescriptor(\.endedAt, order: .reverse)])
        return ((try? context.fetch(query)) ?? []).filter { Calendar.current.isDate($0.endedAt ?? .distantPast, inSameDayAs: date) }
    }

    /// A long break is due after every few focus sessions of the day, until a break has been taken.
    private func defaultMinutes(isBreak: Bool, at date: Date) -> Int {
        longBreak = false
        guard isBreak else { return preferences.focusMinutes }
        if preferences.longBreakEvery > 0 {
            let today = finishedToday(at: date).filter { $0.isBreak || $0.countsTowardProgress }
            longBreak = today.first?.isBreak == false && today.count { !$0.isBreak } % preferences.longBreakEvery == 0
        }
        return longBreak ? preferences.longBreakMinutes : preferences.breakMinutes
    }

    func settingsChanged(resetDuration: Bool = false, at date: Date = .now) {
        guard save() else { return }
        if resetDuration && !item.active { item.budget = Double(defaultMinutes(isBreak: item.isBreak, at: date) * 60) }
        schedule(at: date)
    }

    // MARK: History

    func delete(_ entry: Interval, at date: Date = .now) {
        guard entry.endedAt != nil else { return }
        context.delete(entry)
        guard save(), !item.active, item.isBreak else { return }
        // Only replaces the length when the kind of break changes, so one set on the dial stays.
        let wasLong = longBreak
        let minutes = defaultMinutes(isBreak: true, at: date)
        if longBreak != wasLong { item.budget = Double(minutes * 60) }
    }

    func edit(_ entry: Interval, intention: String, category: String, notes: String) {
        guard entry.endedAt != nil else { return }
        entry.intention = intention
        entry.category = category
        entry.notes = notes
        save()
    }

    // MARK: Backup

    func backup() throws -> Data {
        let query = FetchDescriptor<Interval>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.endedAt)])
        return try Backup(context.fetch(query)).encoded()
    }

    /// Adds what's missing and never changes or removes existing history.
    func restore(_ data: Data) throws -> (added: Int, skipped: Int) {
        let sessions = try Backup(data: data).sessions
        var known = Set(try context.fetch(FetchDescriptor<Interval>()).compactMap(\.startedAt))
        let missing = sessions.filter { known.insert($0.startedAt).inserted }
        missing.forEach { context.insert($0.interval) }
        guard save() else { throw DayError.storage }
        return (missing.count, sessions.count - missing.count)
    }

    func setCalendar(_ enabled: Bool) async {
        guard let calendar else { return }
        if enabled {
            do {
                guard try await calendar.requestAccess() else {
                    errorMessage = "Allow Daymark in System Settings → Privacy & Security → Calendars, then turn this on here."
                    return
                }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        preferences.showCalendar = enabled
        save()
    }

    func setNotifications(_ enabled: Bool) async {
        guard let alerts else { return }
        if enabled {
            requestingPermission = true
            defer { requestingPermission = false }
            do {
                guard try await alerts.authorize() else {
                    errorMessage = "Allow Daymark in System Settings → Notifications, then turn notifications on here."
                    return
                }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        preferences.notifications = enabled
        settingsChanged()
    }

    // MARK: Timer

    func start(isBreak: Bool, minutes: Int?, intention: String?) throws {
        refresh()
        guard !item.active else { throw DayError.alreadyRunning }
        selectBreak(isBreak)
        if let minutes { item.budget = Double(minutes * 60) }
        if let intention { item.intention = intention }
        primary()
        guard item.active else { throw DayError.storage }
    }

    func primary(at date: Date = .now) {
        guard !refresh(at: date) else { return }
        message = nil
        if item.active {
            item.togglePause(at: date)
            if save() {
                sleepPaused = false
                schedule(at: date)
            }
        } else {
            let draft = item
            draft.begin(at: date)
            context.insert(draft)
            if save() {
                schedule(at: date)
            } else {
                item = Interval(isBreak: draft.isBreak, minutes: Int(draft.budget / 60))
                item.intention = draft.intention
                item.category = draft.category
                item.notes = draft.notes
            }
        }
    }

    func canAdjust(_ minutes: Int) -> Bool {
        item.canAdjust(minutes: minutes, at: now) && !(minutes < 0 && blockingLocked)
    }

    func adjust(_ minutes: Int, at date: Date = .now) {
        guard !refresh(at: date), canAdjust(minutes) else { return }
        item.adjust(minutes: minutes, at: date)
        if item.active && save() { schedule(at: date) }
    }

    /// The minutes the dial can be dragged to. Strict mode only allows adding time.
    var dialRange: ClosedRange<Int> {
        let current = max(1, (remaining + 59) / 60)
        return (blockingLocked ? current : 1)...max(180, current)
    }

    /// `target` is the interval the drag began on, which may have ended since.
    func setRemaining(_ minutes: Int, of target: Interval, at date: Date = .now) {
        guard !refresh(at: date), item === target, dialRange.contains(minutes) else { return }
        item.setRemaining(minutes: minutes, at: date)
        if item.active && save() { schedule(at: date) }
    }

    func finish(at date: Date = .now) {
        guard item.active, requestExit(at: date), item.active else { return }
        complete(at: date)
    }

    private func complete(at date: Date) {
        now = date
        item.finish(at: date)
        guard save() else { return }
        let expired = item.timedOut
        let wasBreak = item.isBreak
        message = "\(phase) saved · \(durationText(item.elapsedBeforeRun))"
        if !wasBreak { recordFocus(item, at: date) }
        // A due system notification may still be in the delivery queue.
        if !expired { alerts?.cancel() }
        if preferences.sound && alerts != nil && (!expired || !preferences.notifications),
           date.timeIntervalSince(item.endedAt ?? date) < 3 { Alerts.play() }
        reset(toBreak: !wasBreak, at: date)
    }

    private func recordFocus(_ done: Interval, at date: Date) {
        let today = finishedToday(at: date).filter { !$0.isBreak }
        let total = today.reduce(0) { $0 + $1.elapsedBeforeRun }
        let goal = Double(preferences.goalMinutes * 60)
        if goal > 0, today.contains(where: { $0 === done }), total >= goal, total - done.elapsedBeforeRun < goal {
            message = "Daily goal reached · \(durationText(total)) today"
        }
        guard let calendar, preferences.showCalendar, !preferences.logCalendar.isEmpty, done.countsTowardProgress else { return }
        do { try calendar.add(done, to: preferences.logCalendar) }
        catch { errorMessage = "The session is saved in Daymark, but not in your calendar. \(error.localizedDescription)" }
    }

    func abandon(at date: Date = .now) {
        guard item.active, requestExit(at: date), item.active else { return }
        let isBreak = item.isBreak
        context.delete(item)
        guard save() else { return }
        alerts?.cancel()
        reset(toBreak: isBreak, at: date)
        message = "Discarded · not saved to history"
    }

    private func reset(toBreak isBreak: Bool, at date: Date) {
        stopTicking()
        exitAt = nil
        snoozedUntil = nil
        sleepPaused = false
        item = Interval(isBreak: isBreak, minutes: defaultMinutes(isBreak: isBreak, at: date))
        syncBlocking(at: date)
    }

    @discardableResult
    func refresh(at date: Date = .now) -> Bool {
        let before = now
        now = date
        if let exitAt, date >= exitAt.addingTimeInterval(Self.exitWindow) { self.exitAt = nil }
        if let snoozedUntil, date >= snoozedUntil {
            self.snoozedUntil = nil
            syncBlocking(at: date)
        }
        guard let end = item.deadline else {
            if exitAt == nil && snoozedUntil == nil { stopTicking() }
            return false
        }
        if date >= end {
            complete(at: date)
            return true
        }
        let warning = end.addingTimeInterval(-Double(preferences.warningMinutes * 60))
        if alerts != nil && preferences.sound && !preferences.notifications && before < warning && date >= warning
            && date.timeIntervalSince(warning) < 2 { Alerts.play(warning: true) }
        return false
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    private func startTicking() {
        guard alerts != nil, ticker == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func schedule(at date: Date) {
        syncBlocking(at: date)
        guard let alerts else { return }
        guard item.deadline != nil else {
            if item.paused { alerts.cancel() }
            return
        }
        alerts.schedule(item, preferences: preferences, now: Date()) { [weak self] error in
            self?.errorMessage = "Couldn’t schedule a notification. \(error.localizedDescription)"
        }
        startTicking()
    }
}
