import ServiceManagement
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct TodaySummary: View {
    let goal: Int
    @Query(filter: #Predicate<Interval> { $0.endedAt != nil && !$0.isBreak }, sort: \Interval.endedAt, order: .reverse)
    private var sessions: [Interval]

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let today = sessions.prefix { Calendar.current.isDate($0.endedAt ?? .distantPast, inSameDayAs: timeline.date) }
            let total = today.reduce(0) { $0 + $1.elapsedBeforeRun }
            VStack(alignment: .leading, spacing: 7) {
                Text("TODAY").font(.system(size: 10, weight: .bold)).tracking(1.6).foregroundStyle(Color.muted)
                Text(total == 0 ? "0m" : durationText(total)).font(.system(size: 24, weight: .semibold, design: .rounded))
                if goal > 0 {
                    let target = Double(goal * 60)
                    Capsule().fill(Color.ink.opacity(0.13)).overlay(alignment: .leading) {
                        GeometryReader { bar in
                            Capsule().fill(total >= target ? Color.pine : Color.ember).frame(width: bar.size.width * min(1, total / target))
                        }
                    }.frame(height: 6).accessibilityHidden(true)
                    Text(total >= target ? "\(durationText(target)) goal reached" : "of \(durationText(target)) goal")
                        .foregroundStyle(total >= target ? Color.pine : Color.muted)
                }
                Text("\(today.count) focus \(today.count == 1 ? "session" : "sessions")").foregroundStyle(Color.muted)
            }
        }
    }
}

struct HistoryPage: View {
    @Query(filter: #Predicate<Interval> { $0.endedAt != nil }, sort: \Interval.endedAt, order: .reverse)
    private var history: [Interval]
    @State private var search = ""

    var body: some View {
        let entries = search.isEmpty ? history : history.filter { item in
            [item.title, item.notes, item.category].contains { $0.localizedCaseInsensitiveContains(search) }
        }
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.endedAt ?? .distantPast) }
        VStack(alignment: .leading, spacing: 22) {
            Text("History").font(.largeTitle.bold())
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                TextField("Search intentions, categories and notes", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(12).background(Color.sidebar, in: RoundedRectangle(cornerRadius: 10))
            if entries.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No sessions yet" : "No matching sessions",
                                      systemImage: "clock.arrow.circlepath",
                                      description: Text(search.isEmpty ? "Finished focus sessions and breaks appear here." : "Try a different search."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                            let records = groups[day] ?? []
                            let focus = records.reduce(0.0) { $0 + ($1.isBreak ? 0 : $1.elapsedBeforeRun) }
                            HStack {
                                Text(day, format: .dateTime.weekday(.wide).day().month().year()).fontWeight(.semibold)
                                Spacer()
                                Text("\(durationText(focus)) focus").foregroundStyle(Color.muted)
                            }.padding(.top, 6)
                            ForEach(records) { item in
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: item.isBreak ? "cup.and.saucer" : "scope")
                                        .foregroundStyle(item.isBreak ? Color.pine : Color.ember).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).font(.headline).textSelection(.enabled)
                                        HStack(spacing: 6) {
                                            if let start = item.startedAt { Text(start, style: .time) }
                                            Text(item.isBreak ? "· Break" : "· Focus")
                                            if !item.category.isEmpty { Text("· \(item.category)") }
                                        }.foregroundStyle(Color.muted)
                                        if !item.notes.isEmpty { Text(item.notes).textSelection(.enabled).padding(.top, 4) }
                                    }
                                    Spacer()
                                    Text(durationText(item.elapsedBeforeRun)).fontWeight(.semibold).monospacedDigit()
                                }.padding(15).background(Color.card, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(.horizontal, 34).padding(.top, 30)
    }
}

struct SettingsPage: View {
    let store: DayStore
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var backupResult: String?

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Daymark \(Date.now.formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.backup().write(to: url, options: .atomic)
            backupResult = "Saved to \(url.lastPathComponent)."
        } catch { store.errorMessage = "Couldn’t export your history. \(error.localizedDescription)" }
    }

    private func restoreBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Restore"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let result = try store.restore(Data(contentsOf: url))
            backupResult = "\(result.added) added, \(result.skipped) already in your history."
        } catch { store.errorMessage = error.localizedDescription }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { store.errorMessage = "Couldn’t change launch at login. \(error.localizedDescription)" }
        loginStatus = SMAppService.mainApp.status
    }

    private func number(_ key: ReferenceWritableKeyPath<Preferences, Int>, reset: Bool) -> Binding<Int> {
        Binding(get: { store.preferences[keyPath: key] }, set: { value in
            store.preferences[keyPath: key] = value
            store.settingsChanged(resetDuration: reset)
        })
    }

    var body: some View {
        let settings = store.preferences
        VStack(alignment: .leading, spacing: 18) {
            Text("Settings").font(.largeTitle.bold())
            Form {
                Section {
                    Stepper("Focus · \(settings.focusMinutes) min", value: number(\.focusMinutes, reset: !store.item.isBreak), in: 1...180)
                    Stepper("Break · \(settings.breakMinutes) min", value: number(\.breakMinutes, reset: store.item.isBreak), in: 1...60)
                    Stepper(settings.longBreakEvery == 0 ? "Long breaks · Off"
                                : "Long break after · \(settings.longBreakEvery) \(settings.longBreakEvery == 1 ? "session" : "sessions")",
                            value: number(\.longBreakEvery, reset: store.item.isBreak), in: 0...10)
                    if settings.longBreakEvery > 0 {
                        Stepper("Long break · \(settings.longBreakMinutes) min", value: number(\.longBreakMinutes, reset: store.item.isBreak), in: 1...60)
                    }
                } header: { Text("Default durations") } footer: {
                    Text("Running intervals keep their current duration. When time is up, Daymark saves the interval and waits for you.")
                }
                Section("Daily goal") {
                    Stepper(settings.goalMinutes == 0 ? "Focus goal · Off" : "Focus goal · \(durationText(Double(settings.goalMinutes * 60)))",
                            value: number(\.goalMinutes, reset: false), in: 0...720, step: 15)
                }
                Section {
                    Toggle("Show macOS notifications", isOn: Binding(get: { settings.notifications }, set: { value in
                        Task { await store.setNotifications(value) }
                    })).disabled(store.requestingPermission)
                    Toggle("Play sounds", isOn: Binding(get: { settings.sound }, set: { value in
                        settings.sound = value
                        store.settingsChanged()
                    }))
                    Picker("Ending soon", selection: number(\.warningMinutes, reset: false)) {
                        Text("Off").tag(0)
                        ForEach([1, 2, 5, 10, 15], id: \.self) { minute in Text("\(minute) min before").tag(minute) }
                    }
                } header: { Text("Alerts") } footer: {
                    Text("Warnings apply when more than the selected time remains. Without notifications, sounds play only while Daymark is open.")
                }
                HotKeySection(store: store)
                Section {
                    Toggle("Show today’s events beside the timer", isOn: Binding(get: { settings.showCalendar }, set: { value in
                        Task { await store.setCalendar(value) }
                    }))
                    if settings.showCalendar, let calendar = store.calendar {
                        if calendar.allowed {
                            Picker("Save focus sessions to", selection: Binding(get: { settings.logCalendar }, set: { value in
                                settings.logCalendar = value
                                store.save()
                            })) {
                                Text("Don’t save").tag("")
                                ForEach(calendar.destinations) { Text($0.title).tag($0.id) }
                                if !settings.logCalendar.isEmpty && !calendar.destinations.contains(where: { $0.id == settings.logCalendar }) {
                                    Text("Missing calendar").tag(settings.logCalendar)
                                }
                            }
                        } else { CalendarAccessLink() }
                    }
                } header: { Text("Apple Calendar") } footer: {
                    Text("Sessions shorter than a minute aren’t saved to your calendar.")
                }
                Section("Startup") {
                    Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLaunchAtLogin))
                    if loginStatus == .requiresApproval {
                        Button("Approve Daymark in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Section {
                    HStack {
                        Button("Export history…", action: exportBackup)
                        Button("Restore from backup…", action: restoreBackup)
                        Spacer()
                        if let backupResult { Text(backupResult).foregroundStyle(Color.pine) }
                    }
                } header: { Text("Backup") } footer: {
                    Text("Your sessions and notes are stored only on this Mac. Keep an exported file in iCloud Drive for a second copy. Restoring adds missing sessions and never removes any.")
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden).toggleStyle(.switch)
        }.padding(.horizontal, 30).padding(.top, 30)
    }
}
