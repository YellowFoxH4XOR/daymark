import XCTest
import SwiftData
@testable import Daymark

@MainActor
final class DaymarkTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func database() throws -> ModelContainer {
        try ModelContainer(for: Interval.self, Preferences.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func testPausedFocusSurvivesRestartAndFinishesWithoutCountingPausedTime() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.item.intention = "Write outline"
        store.item.category = "Work"
        store.item.notes = "Opening section"
        store.primary(at: start)
        store.primary(at: start + 90)
        let context = ModelContext(db)
        let restored = try DayStore(context: context, at: start + 390)
        XCTAssertTrue(restored.item.paused)
        XCTAssertEqual(restored.remaining, 1410)
        restored.adjust(5, at: start + 400)
        XCTAssertEqual(restored.remaining, 1710)
        restored.primary(at: start + 450)
        restored.adjust(-5, at: start + 460)
        XCTAssertEqual(restored.item.deadline, start + 1860)
        restored.finish(at: start + 510)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<Interval>()).first)
        XCTAssertEqual(record.elapsedBeforeRun, 150)
        XCTAssertEqual(record.title, "Write outline")
        XCTAssertEqual(record.notes, "Opening section")
        XCTAssertEqual(record.category, "Work")
        XCTAssertFalse(record.timedOut)
        XCTAssertTrue(restored.item.isBreak)
        XCTAssertFalse(restored.item.active)
    }

    func testExpiredWhileClosedSavesOnceAtDeadlineAndDoesNotStartBreak() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        let restored = try DayStore(context: ModelContext(db), at: start + 7200)
        XCTAssertFalse(restored.item.active)
        XCTAssertEqual(restored.remaining, 300)
        restored.refresh(at: start + 7300)
        let verification = ModelContext(db)
        let records = try verification.fetch(FetchDescriptor<Interval>())
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.endedAt, start + 1500)
        XCTAssertEqual(record.elapsedBeforeRun, 1500)
        XCTAssertTrue(record.timedOut)
    }

    func testBreakExpiryWinsOverLateActionAndAbandonDoesNotCreateHistory() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.selectBreak(true)
        store.primary(at: start)
        store.abandon(at: start + 300)
        XCTAssertFalse(store.item.isBreak)
        XCTAssertFalse(store.item.active)
        store.primary(at: start + 301)
        store.abandon(at: start + 307)
        let entries = try db.mainContext.fetch(FetchDescriptor<Interval>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries.first?.isBreak == true)
        XCTAssertEqual(entries.first?.elapsedBeforeRun, 300)
    }

    func testAdjustmentsCannotEraseElapsedTimeOrReviveExpiredSession() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        store.adjust(-5, at: start + 1140)
        XCTAssertEqual(store.remaining, 60)
        store.adjust(-5, at: start + 1141)
        XCTAssertEqual(store.remaining, 59)
        store.adjust(5, at: start + 1200)
        XCTAssertFalse(store.item.active)
        XCTAssertEqual(store.remaining, 300)
        XCTAssertEqual(clockText(3601), "1:00:01")
    }

    func testSiteRulesMatchSubdomainsAndPathsWithoutCatchingLookalikes() {
        let deny = SiteRules("YouTube.com\n https://www.reddit.com/r/all/ \n\nnot a site\n*.x.com", allowOnly: false)
        XCTAssertEqual(deny.rules.count, 3)
        for blocked in ["https://youtube.com", "https://m.youtube.com/watch?v=1", "http://www.youtube.com:80/",
                        "https://old.reddit.com/r/all/top", "https://x.com/home"] {
            XCTAssertTrue(deny.blocks(blocked), blocked)
        }
        for open in ["https://notyoutube.com", "https://youtube.com.evil.io", "https://reddit.com/r/allotment",
                     "https://reddit.com", "https://netflix.com/x.com", "file:///youtube.com", "about:blank", "missing value", ""] {
            XCTAssertFalse(deny.blocks(open), open)
        }
        let allow = SiteRules("github.com", allowOnly: true)
        XCTAssertFalse(allow.blocks("https://gist.github.com/a"))
        XCTAssertTrue(allow.blocks("https://youtube.com"))
        XCTAssertFalse(allow.blocks("chrome://newtab/"))
        XCTAssertFalse(SiteRules("\n", allowOnly: true).blocks("https://youtube.com"))
    }

    func testStrictModeDelaysEveryEarlyExitAndPermissionLapses() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.preferences.strict = true
        store.preferences.blockApps = true
        store.preferences.blockedApps = ["com.example.chat"]
        store.primary(at: start)
        store.adjust(-5, at: start + 1)
        XCTAssertEqual(store.item.budget, 1500)
        store.snooze(at: start + 1)
        XCTAssertNotNil(store.policy)
        store.finish(at: start + 10)
        store.abandon(at: start + 69)
        XCTAssertTrue(store.item.active)
        store.refresh(at: start + 130)
        XCTAssertNil(store.exitAt)
        store.primary(at: start + 140)
        XCTAssertTrue(store.item.paused)
        XCTAssertNotNil(store.policy)
        store.finish(at: start + 150)
        XCTAssertTrue(store.item.active)
        store.finish(at: start + 210)
        XCTAssertFalse(store.item.active)
        XCTAssertNil(store.policy)
        XCTAssertTrue(store.item.isBreak)
        store.primary(at: start + 220)
        store.finish(at: start + 221)
        XCTAssertFalse(store.item.active)
    }

    func testStrictFocusStillEndsOnTimeWhileExitIsPending() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.preferences.strict = true
        store.primary(at: start)
        store.finish(at: start + 1490)
        store.refresh(at: start + 1500)
        XCTAssertFalse(store.item.active)
        XCTAssertNil(store.exitAt)
    }

    func testBlockingFollowsPauseSnoozeAndBreakRules() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.preferences.blockSites = true
        store.preferences.blockedSites = "youtube.com"
        store.settingsChanged()
        XCTAssertNil(store.policy)
        store.primary(at: start)
        XCTAssertNotNil(store.policy)
        store.snooze(at: start + 5)
        XCTAssertNil(store.policy)
        store.refresh(at: start + 184)
        XCTAssertNil(store.policy)
        store.refresh(at: start + 185)
        XCTAssertNotNil(store.policy)
        store.primary(at: start + 190)
        XCTAssertNil(store.policy)
        store.finish(at: start + 200)
        store.primary(at: start + 201)
        XCTAssertNil(store.policy)
        store.preferences.blockDuringBreaks = true
        store.settingsChanged()
        XCTAssertNotNil(store.policy)
    }

    func testStatsCountStreakThroughYesterdayAndGroupCategories() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func focus(daysAgo: Int, minutes: Double, category: String) -> Interval {
            let item = Interval(isBreak: false, minutes: 60)
            item.category = category
            item.elapsedBeforeRun = minutes * 60
            item.endedAt = calendar.date(byAdding: .day, value: -daysAgo, to: start)
            return item
        }
        let items = [focus(daysAgo: 1, minutes: 30, category: "Work"), focus(daysAgo: 2, minutes: 20, category: ""),
                     focus(daysAgo: 2, minutes: 15, category: "Work"), focus(daysAgo: 4, minutes: 10, category: "Study"),
                     focus(daysAgo: 7, minutes: 50, category: "Work")]
        let stats = FocusStats(items, days: 7, now: start, calendar: calendar)
        XCTAssertEqual(stats.streak, 2)
        XCTAssertEqual(stats.sessions, 4)
        XCTAssertEqual(stats.total, 75 * 60)
        XCTAssertEqual(stats.days.count, 7)
        XCTAssertEqual(stats.categories.map(\.id), ["Work", "No category", "Study"])
        XCTAssertEqual(FocusStats([], days: 7, now: start, calendar: calendar).streak, 0)
    }

    private func local(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        // March 2027 starts on a Monday.
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute)))
    }

    func testScheduleWindowsCoverWeekdaysOvernightAndFullDays() throws {
        let morning = BlockWindow(days: [2, 3, 4, 5, 6], start: 540, end: 720)
        XCTAssertTrue(morning.contains(try local(1, 9)))
        XCTAssertTrue(morning.contains(try local(5, 11, 59)))
        XCTAssertFalse(morning.contains(try local(1, 8, 59)))
        XCTAssertFalse(morning.contains(try local(1, 12)))
        XCTAssertFalse(morning.contains(try local(6, 10)))
        let night = BlockWindow(days: [7], start: 22 * 60, end: 6 * 60)
        XCTAssertTrue(night.contains(try local(6, 23)))
        XCTAssertTrue(night.contains(try local(7, 5, 59)))
        XCTAssertFalse(night.contains(try local(7, 6)))
        XCTAssertFalse(night.contains(try local(6, 5)))
        XCTAssertFalse(night.contains(try local(7, 23)))
        let allDay = BlockWindow(days: [1], start: 0, end: 0)
        XCTAssertTrue(allDay.contains(try local(7, 0)))
        XCTAssertTrue(allDay.contains(try local(7, 23, 59)))
        XCTAssertFalse(allDay.contains(try local(8, 0)))
        XCTAssertFalse(BlockWindow(enabled: false).contains(try local(1, 10)))
        XCTAssertEqual(BlockWindow.nextChange([morning, night], after: try local(1, 9)), try local(1, 12))
        XCTAssertEqual(BlockWindow.nextChange([morning, night], after: try local(1, 23)), try local(2, 6))
        XCTAssertNil(BlockWindow.nextChange([BlockWindow(enabled: false)], after: start))
    }

    func testScheduleBlocksWithoutTimerAndLiftsForSnoozeBreaksAndClosingTime() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: try local(1, 8))
        store.preferences.blockApps = true
        store.preferences.blockedApps = ["com.example.chat"]
        store.preferences.blockWindows = [BlockWindow()]
        store.settingsChanged(at: try local(1, 8))
        XCTAssertNil(store.policy)
        let open = try local(1, 9)
        store.clockChanged(at: open)
        XCTAssertNotNil(store.policy)
        store.snooze(at: open + 60)
        XCTAssertNil(store.policy)
        store.refresh(at: open + 240)
        XCTAssertNotNil(store.policy)
        store.selectBreak(true, at: open + 300)
        store.primary(at: open + 300)
        XCTAssertNil(store.policy)
        store.finish(at: open + 360)
        XCTAssertNotNil(store.policy)
        store.primary(at: open + 400)
        store.primary(at: open + 460)
        XCTAssertTrue(store.item.paused)
        XCTAssertNotNil(store.policy)
        let restored = try DayStore(context: ModelContext(db), at: open + 500)
        XCTAssertNotNil(restored.policy)
        restored.clockChanged(at: try local(1, 12))
        XCTAssertNil(restored.policy)
    }

    func testDialCountsPastTwelveAndStopsAtItsLimitsWithoutSlack() {
        let turn = 2 * Double.pi
        var drag = DialDrag(minutes: 55, angle: 55 / 60 * turn - .pi / 2 - turn, range: 1...180)
        XCTAssertEqual(drag.move(to: -.pi / 2), 60)
        XCTAssertEqual(drag.move(to: -.pi / 2 + turn / 12), 65)
        XCTAssertEqual(drag.move(to: -.pi / 2 - turn / 12), 55)
        var low = DialDrag(minutes: 2, angle: 0, range: 1...180)
        XCTAssertEqual(low.move(to: -turn / 4), 1)
        XCTAssertEqual(low.move(to: -turn / 4 + turn / 60), 2)
        var acrossSeam = DialDrag(minutes: 30, angle: .pi - 0.05, range: 1...180)
        XCTAssertEqual(acrossSeam.move(to: -.pi + 0.05), 31)
    }

    func testDraggingKeepsElapsedTimeAndStrictModeOnlyAddsTime() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        let first = store.item
        store.setRemaining(40, of: first, at: start)
        XCTAssertEqual(store.remaining, 2400)
        store.primary(at: start)
        store.setRemaining(10, of: first, at: start + 300)
        XCTAssertEqual(store.item.deadline, start + 900)
        XCTAssertEqual(store.item.elapsed(at: start + 300), 300)
        store.preferences.strict = true
        store.setRemaining(5, of: first, at: start + 301)
        XCTAssertEqual(store.item.deadline, start + 900)
        store.setRemaining(20, of: first, at: start + 360)
        XCTAssertEqual(store.item.deadline, start + 1560)
        store.setRemaining(30, of: first, at: start + 1600)
        XCTAssertTrue(store.item.isBreak)
        XCTAssertEqual(store.remaining, 300)
        store.setRemaining(30, of: first, at: start + 1601)
        XCTAssertEqual(store.remaining, 300)
    }

    func testLongBreakFollowsEveryFourthSessionOnceAndRestartsNextDay() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: try local(1, 9))
        func focus(at date: Date) {
            store.selectBreak(false, at: date)
            store.primary(at: date)
            store.finish(at: date + 60)
        }
        for index in 0..<4 {
            XCTAssertFalse(store.longBreak)
            focus(at: try local(1, 9 + index))
        }
        XCTAssertEqual(store.remaining, 900)
        store.selectBreak(false, at: try local(1, 13))
        store.selectBreak(true, at: try local(1, 13))
        XCTAssertEqual(store.remaining, 900)
        store.primary(at: try local(1, 13))
        store.abandon(at: try local(1, 13, 1))
        XCTAssertEqual(store.remaining, 900)
        store.primary(at: try local(1, 13, 2))
        store.finish(at: try local(1, 13, 10))
        store.selectBreak(true, at: try local(1, 13, 11))
        XCTAssertEqual(store.remaining, 300)
        focus(at: try local(2, 9))
        XCTAssertEqual(store.remaining, 300)
        store.preferences.longBreakEvery = 1
        store.settingsChanged(resetDuration: true, at: try local(2, 10))
        XCTAssertEqual(store.remaining, 900)
        store.preferences.longBreakEvery = 0
        store.settingsChanged(resetDuration: true, at: try local(2, 10))
        XCTAssertEqual(store.remaining, 300)
    }

    func testGoalIsAnnouncedOnlyBySessionThatReachesIt() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: try local(1, 9))
        store.preferences.goalMinutes = 30
        for (hour, reached) in [(9, false), (10, true), (11, false)] {
            let date = try local(1, hour)
            store.selectBreak(false, at: date)
            store.primary(at: date)
            store.finish(at: date + 1200)
            XCTAssertEqual(store.message?.contains("goal") == true, reached, "\(hour)")
        }
        XCTAssertEqual(durationText(7200), "2h")
    }

    func testBackupRestoresMissingSessionsOnceAndRejectsBadFiles() throws {
        let source = try database()
        let store = try DayStore(context: source.mainContext, at: start + 0.123456)
        store.item.intention = "Résumé \"draft\""
        store.item.category = "Work"
        store.item.notes = "Line one\nLine two"
        store.primary(at: start + 0.123456)
        store.finish(at: start + 90.5)
        store.primary(at: start + 100)
        store.finish(at: start + 160)
        store.primary(at: start + 200)
        let data = try store.backup()
        XCTAssertEqual(try store.restore(data).added, 0)

        let target = try database()
        let other = try DayStore(context: target.mainContext, at: start)
        let result = try other.restore(data)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(try other.restore(data).skipped, 2)
        let sessions = try target.mainContext.fetch(FetchDescriptor<Interval>(sortBy: [SortDescriptor(\.endedAt)]))
        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions.first?.title, "Résumé \"draft\"")
        XCTAssertEqual(sessions.first?.notes, "Line one\nLine two")
        XCTAssertEqual(sessions.first?.startedAt, start + 0.123456)
        XCTAssertEqual(sessions.last?.isBreak, true)
        for bad in ["", "{}", "[1]", #"{"version":1}"#, #"{"version":2,"sessions":[]}"#,
                    String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"elapsed\" : 60", with: "\"elapsed\" : -60")] {
            XCTAssertThrowsError(try other.restore(Data(bad.utf8)), bad)
        }
        XCTAssertEqual(try target.mainContext.fetchCount(FetchDescriptor<Interval>()), 2)
    }

    private func scheduledStore(_ db: ModelContainer, strict: Bool, at date: Date) throws -> DayStore {
        let store = try DayStore(context: db.mainContext, at: date)
        store.preferences.strict = strict
        store.preferences.blockApps = true
        store.preferences.blockedApps = ["com.example.chat"]
        store.preferences.blockWindows = [BlockWindow()]
        store.settingsChanged(at: date)
        store.snooze(at: date + 1)
        XCTAssertNil(store.policy)
        return store
    }

    func testStrictFocusEndsAnEarlierSnooze() throws {
        let open = try local(1, 9, 30)
        let strictDB = try database(), relaxedDB = try database()
        let strict = try scheduledStore(strictDB, strict: true, at: open)
        strict.primary(at: open + 2)
        XCTAssertNotNil(strict.policy)
        XCTAssertNil(strict.snoozedUntil)
        let relaxed = try scheduledStore(relaxedDB, strict: false, at: open)
        relaxed.primary(at: open + 2)
        XCTAssertNil(relaxed.policy)
        relaxed.preferences.strict = true
        relaxed.settingsChanged(at: open + 3)
        XCTAssertNotNil(relaxed.policy)
    }

    func testSleepPausesFocusOnlyAndNeverOverridesTheUser() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.preferences.blockApps = true
        store.preferences.blockedApps = ["com.example.chat"]
        store.primary(at: start)
        store.willSleep(at: start + 300)
        store.clockChanged(at: start + 4000)
        XCTAssertNotNil(store.policy)
        store.didWake(at: start + 7200)
        XCTAssertFalse(store.item.paused)
        XCTAssertEqual(store.remaining, 1200)
        XCTAssertEqual(store.item.deadline, start + 8400)

        store.primary(at: start + 7210)
        store.willSleep(at: start + 7220)
        store.didWake(at: start + 9000)
        XCTAssertTrue(store.item.paused)
        XCTAssertNil(store.policy)
        store.primary(at: start + 9001)

        // The user reaches the timer before the wake notification does.
        store.willSleep(at: start + 9010)
        store.finish(at: start + 9100)
        XCTAssertTrue(store.item.isBreak)
        store.didWake(at: start + 9101)
        XCTAssertFalse(store.item.active)

        store.primary(at: start + 9200)
        store.willSleep(at: start + 9210)
        store.didWake(at: start + 9300)
        XCTAssertEqual(store.item.deadline, start + 9500)
        store.willSleep(at: start + 9310)
        store.didWake(at: start + 9600)
        XCTAssertFalse(store.item.active)
        XCTAssertFalse(store.item.isBreak)
    }

    func testExpiredFocusCompletesInsteadOfPausingForSleep() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        store.willSleep(at: start + 1500)
        store.didWake(at: start + 1600)
        XCTAssertTrue(store.item.isBreak)
        XCTAssertFalse(store.item.active)
        XCTAssertEqual(try db.mainContext.fetch(FetchDescriptor<Interval>()).first?.elapsedBeforeRun, 1500)
    }

    func testQuittingPausesFocusUntilResumedButBreaksRunOn() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        store.prepareToQuit(at: start + 60)
        let context = ModelContext(db)
        let restored = try DayStore(context: context, at: start + 7200)
        XCTAssertTrue(restored.item.paused)
        XCTAssertEqual(restored.remaining, 1440)
        restored.didWake(at: start + 7201)
        XCTAssertTrue(restored.item.paused)
        restored.primary(at: start + 7210)
        restored.finish(at: start + 7270)
        restored.primary(at: start + 7300)
        restored.prepareToQuit(at: start + 7310)
        let later = try DayStore(context: ModelContext(db), at: start + 9000)
        XCTAssertFalse(later.item.active)
        XCTAssertFalse(later.item.isBreak)
    }

    func testBackupAcceptsSessionsFinishedAfterTheClockMovedBack() throws {
        let source = try database()
        let store = try DayStore(context: source.mainContext, at: start)
        store.primary(at: start)
        store.finish(at: start - 3000)
        let saved = try XCTUnwrap(source.mainContext.fetch(FetchDescriptor<Interval>()).first)
        XCTAssertEqual(saved.endedAt, start)
        // Written by a version that stored the earlier end.
        saved.endedAt = start - 3000
        let target = try database()
        let other = try DayStore(context: target.mainContext, at: start)
        XCTAssertEqual(try other.restore(try store.backup()).added, 1)
        let old = Data(#"{"version":1,"sessions":[{"isBreak":false,"intention":"","category":"","notes":"","planned":1500,"elapsed":60,"startedAt":900,"endedAt":100,"timedOut":false}]}"#.utf8)
        XCTAssertEqual(try other.restore(old).added, 1)
        for item in try target.mainContext.fetch(FetchDescriptor<Interval>()) { XCTAssertEqual(item.endedAt, item.startedAt) }
    }

    func testVeryShortSessionsEarnNoLongBreakOrStreak() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: try local(1, 9))
        func focus(at date: Date, seconds: Double) {
            store.selectBreak(false, at: date)
            store.primary(at: date)
            store.finish(at: date + seconds)
        }
        for minute in 0..<4 { focus(at: try local(1, 9, minute), seconds: 1) }
        XCTAssertFalse(store.longBreak)
        for minute in 0..<4 { focus(at: try local(1, 10, minute * 2), seconds: 60) }
        XCTAssertTrue(store.longBreak)
        store.primary(at: try local(1, 11))
        store.finish(at: try local(1, 11, 10))
        focus(at: try local(1, 12), seconds: 1)
        XCTAssertFalse(store.longBreak)

        let brief = Interval(isBreak: false, minutes: 25)
        brief.elapsedBeforeRun = 1
        brief.endedAt = start
        let stats = FocusStats([brief], days: 7, now: start)
        XCTAssertEqual(stats.streak, 0)
        XCTAssertEqual(stats.sessions, 1)
    }

    func testDeletingASessionUpdatesTheLongBreakButKeepsAChosenLength() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: try local(1, 9))
        var entries: [Interval] = []
        for hour in 9..<13 {
            let date = try local(1, hour)
            store.selectBreak(false, at: date)
            store.primary(at: date)
            entries.append(store.item)
            store.finish(at: date + 60)
        }
        XCTAssertEqual(store.remaining, 900)
        store.delete(entries[3], at: try local(1, 13))
        XCTAssertFalse(store.longBreak)
        XCTAssertEqual(store.remaining, 300)
        store.setRemaining(8, of: store.item, at: try local(1, 13))
        store.delete(entries[2], at: try local(1, 13))
        XCTAssertEqual(store.remaining, 480)
    }

    func testSitePathsIgnoreCaseButKeepSegments() {
        let rules = SiteRules("reddit.com/r/All", allowOnly: false)
        XCTAssertTrue(rules.blocks("https://www.reddit.com/r/all/top"))
        XCTAssertTrue(rules.blocks("https://reddit.com/R/ALL"))
        XCTAssertFalse(rules.blocks("https://reddit.com/r/allotment"))
    }

    func testHistoryEditsAndDeletesOnlyFinishedSessions() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        let entry = store.item
        store.edit(entry, intention: "No", category: "No", notes: "No")
        store.delete(entry)
        XCTAssertEqual(entry.intention, "")
        XCTAssertTrue(store.item.active)
        store.finish(at: start + 90)
        store.edit(entry, intention: "Write", category: "Work", notes: "Draft")
        let check = ModelContext(db)
        let saved = try XCTUnwrap(check.fetch(FetchDescriptor<Interval>()).first)
        XCTAssertEqual([saved.intention, saved.category, saved.notes], ["Write", "Work", "Draft"])
        XCTAssertEqual(saved.elapsedBeforeRun, 90)
        store.delete(entry)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<Interval>()), 0)
    }

    func testShortcutsRefuseCombinationsThatWouldBreakTyping() throws {
        XCTAssertEqual(HotKey(Preferences().toggleHotKey)?.label, "⌃⌥⌘P")
        XCTAssertNil(HotKey(code: 8, flags: .command, characters: "c"))
        XCTAssertNil(HotKey(code: 8, flags: [.option, .shift], characters: "c"))
        XCTAssertNil(HotKey(code: 8, flags: [], characters: "c"))
        XCTAssertEqual(HotKey(code: 96, flags: [], characters: nil)?.label, "F5")
        let space = try XCTUnwrap(HotKey(code: 49, flags: [.control, .shift], characters: " "))
        XCTAssertEqual(HotKey(space.text), space)
        XCTAssertEqual(space.label, "⌃⇧Space")
        XCTAssertNil(HotKey(""))
    }

    func testNewDefaultsApplyOnNextIntervalNotDuringCurrentRun() throws {
        let db = try database()
        let store = try DayStore(context: db.mainContext, at: start)
        store.primary(at: start)
        store.preferences.focusMinutes = 40
        store.preferences.breakMinutes = 7
        store.settingsChanged(resetDuration: true)
        let restored = try DayStore(context: ModelContext(db), at: start + 180)
        XCTAssertEqual(restored.remaining, 1320)
        restored.finish(at: start + 200)
        XCTAssertEqual(restored.remaining, 420)
        restored.selectBreak(false)
        XCTAssertEqual(restored.remaining, 2400)
    }
}
