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

/// A copy of an entry, so an open sheet or dialog never reads one that has been deleted.
private struct EntryDraft: Identifiable {
    let id: PersistentIdentifier
    let isBreak: Bool
    let title: String
    let recorded: String
    var intention: String
    var category: String
    var notes: String

    init(_ entry: Interval) {
        id = entry.id
        isBreak = entry.isBreak
        title = entry.title
        let times = [entry.startedAt, entry.endedAt].compactMap { $0?.formatted(date: .omitted, time: .shortened) }
        recorded = [entry.endedAt?.formatted(date: .abbreviated, time: .omitted), times.joined(separator: " – "),
                    durationText(entry.elapsedBeforeRun)].compactMap { $0 }.joined(separator: " · ")
        intention = entry.intention
        category = entry.category
        notes = entry.notes
    }
}

private struct EntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: EntryDraft
    let save: (EntryDraft) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(draft.isBreak ? "Edit break" : "Edit focus session").font(.title2.bold())
                Text(draft.recorded).foregroundStyle(Color.muted).monospacedDigit()
            }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.line").foregroundStyle(Color.muted).frame(width: 18)
                    TextField("Title", text: $draft.intention).font(.system(size: 15, weight: .medium))
                }.frame(height: 47)
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "tag").foregroundStyle(Color.muted).frame(width: 18)
                    TextField("Category", text: $draft.category)
                }.frame(height: 39)
                Divider()
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "note.text").foregroundStyle(Color.muted).frame(width: 18)
                    TextField("Session notes", text: $draft.notes, axis: .vertical).lineLimit(4...10)
                }.padding(.vertical, 11)
            }
            .textFieldStyle(.plain).padding(.horizontal, 15)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.rule))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(draft)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 420)
        .foregroundStyle(Color.ink).tint(.ember).background(Color.paper)
    }
}

struct HistoryPage: View {
    let store: DayStore
    @Query(filter: #Predicate<Interval> { $0.endedAt != nil }, sort: \Interval.endedAt, order: .reverse)
    private var history: [Interval]
    @State private var search = ""
    @State private var editing: EntryDraft?
    @State private var deleting: EntryDraft?

    private func stored(_ draft: EntryDraft) -> Interval? { history.first { $0.id == draft.id } }

    private var editingGone: Bool { editing.map { stored($0) == nil } ?? false }

    @ViewBuilder private func actions(_ item: Interval) -> some View {
        Button("Edit…", systemImage: "pencil") { editing = EntryDraft(item) }
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = EntryDraft(item) }
    }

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
                                    Menu { actions(item) } label: {
                                        Image(systemName: "ellipsis").foregroundStyle(Color.muted)
                                            .frame(width: 22, height: 18).contentShape(Rectangle())
                                    }
                                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                                    .help("Edit or delete").accessibilityLabel("Edit or delete \(item.title)")
                                }.padding(15).background(Color.card, in: RoundedRectangle(cornerRadius: 12))
                                    .contextMenu { actions(item) }
                            }
                        }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(.horizontal, 34).padding(.top, 30)
            .sheet(item: $editing) { draft in
                EntryEditor(draft: draft) { draft in
                    guard let entry = stored(draft) else { return }
                    store.edit(entry, intention: draft.intention, category: draft.category, notes: draft.notes)
                }
            }
            .onChange(of: editingGone) { if editingGone { editing = nil } }
            .confirmationDialog("Delete this session?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { draft in
                Button("Delete", role: .destructive) { if let entry = stored(draft) { store.delete(entry) } }
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text("“\(draft.title)” will be removed from your history. This can’t be undone.")
            }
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
