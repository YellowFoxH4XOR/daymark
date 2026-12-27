import AppIntents

struct StartFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static let description = IntentDescription("Starts a focus session, with blocking if you turned it on.")

    @Parameter(title: "Minutes", inclusiveRange: (1, 180)) var minutes: Int?
    @Parameter(title: "Intention") var intention: String?
    @Dependency private var store: DayStore

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try store.start(isBreak: false, minutes: minutes, intention: intention)
        return .result(dialog: "Focus started. \(clockText(store.remaining)) to go.")
    }
}

struct StartBreakIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Break"
    static let description = IntentDescription("Starts a break.")

    @Parameter(title: "Minutes", inclusiveRange: (1, 60)) var minutes: Int?
    @Dependency private var store: DayStore

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try store.start(isBreak: true, minutes: minutes, intention: nil)
        return .result(dialog: "Break started. \(clockText(store.remaining)) to go.")
    }
}

struct TogglePauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume"
    static let description = IntentDescription("Pauses the running interval, or resumes a paused one.")

    @Dependency private var store: DayStore

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        store.refresh()
        guard store.item.active else { throw DayError.nothingRunning }
        store.primary()
        return .result(dialog: store.item.paused ? "Paused." : "Resumed.")
    }
}

struct FinishIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish Interval"
    static let description = IntentDescription("Ends the running interval and saves it to history. Strict mode still applies.")

    @Dependency private var store: DayStore

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        store.refresh()
        guard store.item.active else { throw DayError.nothingRunning }
        store.finish()
        if store.item.active {
            guard let exitAt = store.exitAt else { throw DayError.storage }
            throw DayError.strict(seconds: Int(ceil(exitAt.timeIntervalSince(store.now))))
        }
        return .result(dialog: "Saved to history.")
    }
}

struct RemainingTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Remaining Minutes"
    static let description = IntentDescription("Returns the minutes left in the current interval, or 0 when nothing is running.")

    @Dependency private var store: DayStore

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        store.refresh()
        return .result(value: store.item.active ? (store.remaining + 59) / 60 : 0)
    }
}

struct DaymarkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartFocusIntent(), phrases: ["Start focus in \(.applicationName)"],
                    shortTitle: "Start Focus", systemImageName: "scope")
        AppShortcut(intent: StartBreakIntent(), phrases: ["Start a break in \(.applicationName)"],
                    shortTitle: "Start Break", systemImageName: "cup.and.saucer")
        AppShortcut(intent: TogglePauseIntent(), phrases: ["Pause \(.applicationName)", "Resume \(.applicationName)"],
                    shortTitle: "Pause or Resume", systemImageName: "playpause")
        AppShortcut(intent: FinishIntent(), phrases: ["Finish my \(.applicationName) session"],
                    shortTitle: "Finish", systemImageName: "checkmark")
    }
}
