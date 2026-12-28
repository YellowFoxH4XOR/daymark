import SwiftUI
import UniformTypeIdentifiers

struct BlockingPage: View {
    let store: DayStore
    @State private var shortcuts: [String] = []

    private func setting<Value>(_ key: ReferenceWritableKeyPath<Preferences, Value>) -> Binding<Value> {
        Binding(get: { store.preferences[keyPath: key] }, set: { value in
            store.preferences[keyPath: key] = value
            store.settingsChanged()
        })
    }

    var body: some View {
        let settings = store.preferences
        VStack(alignment: .leading, spacing: 18) {
            Text("Blocking").font(.largeTitle.bold())
            if store.blockingLocked {
                Label("Strict mode is on, so these settings are locked until your focus ends.", systemImage: "lock.fill")
                    .foregroundStyle(Color.ember)
            }
            // Outside the form, so access can still be fixed while strict mode locks the settings.
            ForEach(Browser.allCases.filter { store.enforcer?.problems[$0] != nil }, id: \.self) { browser in
                HStack {
                    Label(store.enforcer?.problems[browser] ?? "", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.ember)
                    Spacer()
                    Link("Open Automation settings",
                         destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            }
            Form {
                Section {
                    Toggle("Block apps", isOn: setting(\.blockApps))
                    ForEach(settings.blockedApps, id: \.self) { id in
                        AppRow(id: id) { setting(\.blockedApps).wrappedValue.removeAll { $0 == id } }
                    }
                    AddAppMenu(blocked: setting(\.blockedApps))
                } header: { Text("Apps") } footer: {
                    Text("A blocked app is hidden when you switch to it. It keeps running, so no work is lost.")
                }
                Section {
                    Toggle("Block websites", isOn: setting(\.blockSites))
                    Picker("Mode", selection: setting(\.allowListOnly)) {
                        Text("Block these sites").tag(false)
                        Text("Allow only these sites").tag(true)
                    }.pickerStyle(.segmented)
                    if settings.allowListOnly {
                        SiteEditor(text: setting(\.allowedSites)).id("allowed")
                    } else {
                        SiteEditor(text: setting(\.blockedSites)).id("blocked")
                    }
                } header: { Text("Websites") } footer: {
                    Text("One site per line, such as youtube.com or reddit.com/r/all. Subdomains are included. Works in Safari, Chrome, Arc, Brave, Edge and Vivaldi. macOS asks for permission once per browser. Firefox isn’t supported.")
                }
                Section {
                    ForEach(settings.blockWindows) { window in
                        WindowRow(window: Binding(
                            get: { settings.blockWindows.first { $0.id == window.id } ?? window },
                            set: { value in
                                let windows = setting(\.blockWindows)
                                windows.wrappedValue = windows.wrappedValue.map { $0.id == value.id ? value : $0 }
                            })) { setting(\.blockWindows).wrappedValue.removeAll { $0.id == window.id } }
                    }
                    Button("Add a time") { setting(\.blockWindows).wrappedValue.append(BlockWindow()) }
                    if !settings.blockWindows.isEmpty && !settings.blockApps && !settings.blockSites {
                        Text("Nothing will be blocked yet. Turn on Block apps or Block websites above.").foregroundStyle(Color.ember)
                    }
                } header: { Text("Schedule") } footer: {
                    Text("Your apps and websites are always blocked during focus. A schedule also blocks them at set times, even without a timer. Daymark must be open. Running a break lifts blocking unless you keep it on below.")
                }
                Section("Rules") {
                    Toggle(isOn: setting(\.blockDuringBreaks)) {
                        Text("Keep blocking during breaks")
                    }
                    Toggle(isOn: setting(\.strict)) {
                        Text("Strict mode")
                        Text("Ending focus early or quitting takes a 60-second wait. Pausing doesn’t lift blocking, and snooze is off.")
                    }
                }
                Section {
                    ShortcutPicker(title: "When focus starts", names: shortcuts, selection: setting(\.focusOnShortcut))
                    ShortcutPicker(title: "When focus ends", names: shortcuts, selection: setting(\.focusOffShortcut))
                    HStack {
                        Button("Open Shortcuts") { NSWorkspace.shared.open(URL(string: "shortcuts://create-shortcut")!) }
                        Button("Refresh list") { Task { await loadShortcuts() } }
                    }
                } header: { Text("Do Not Disturb") } footer: {
                    Text("Create two shortcuts with the Set Focus action: one that turns Do Not Disturb on, one that turns it off. Then choose them here.")
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).toggleStyle(.switch)
            .disabled(store.blockingLocked)
        }
        .padding(.horizontal, 30).padding(.top, 30)
        .task { await loadShortcuts() }
    }

    private func loadShortcuts() async {
        do {
            shortcuts = try await Command.run("/usr/bin/shortcuts", ["list"]).split(whereSeparator: \.isNewline).map(String.init)
        } catch { store.errorMessage = "Couldn’t list your shortcuts. \(error.localizedDescription)" }
    }
}

private struct ShortcutPicker: View {
    let title: String
    let names: [String]
    @Binding var selection: String

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Do nothing").tag("")
            ForEach(names, id: \.self) { Text($0).tag($0) }
            if !selection.isEmpty && !names.contains(selection) { Text("\(selection) (missing)").tag(selection) }
        }
    }
}

private struct SiteEditor: View {
    @Binding var text: String
    @State private var draft: String

    init(text: Binding<String>) {
        _text = text
        _draft = State(initialValue: text.wrappedValue)
    }

    var body: some View {
        let ignored = SiteRules.lines(draft).filter { SiteRules.Rule($0) == nil }
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $draft)
                .font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(8).frame(height: 104)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.rule))
                .accessibilityLabel("Websites, one per line")
            if !ignored.isEmpty {
                Text("Not a website address: \(ignored.joined(separator: ", "))").foregroundStyle(Color.ember)
            }
        }
        // Waits for a pause in typing so a half-typed address never becomes a rule.
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { commit() }
        }
        .onDisappear(perform: commit)
    }

    private func commit() { if text != draft { text = draft } }
}

private struct WindowRow: View {
    @Binding var window: BlockWindow
    let remove: () -> Void

    var body: some View {
        let calendar = Calendar.current
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // A form stretches a picker's own label across the row, so the labels are separate.
                Text("From").accessibilityHidden(true)
                DatePicker("From", selection: time(\.start), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Text("to").accessibilityHidden(true)
                DatePicker("To", selection: time(\.end), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                if window.end <= window.start { Text("next day").foregroundStyle(Color.muted) }
                Spacer()
                Toggle("On", isOn: $window.enabled).labelsHidden()
                Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Remove this time")
            }
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = (calendar.firstWeekday - 1 + offset) % 7 + 1
                    let on = window.days.contains(day)
                    Button { if on { window.days.remove(day) } else { window.days.insert(day) } } label: {
                        Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1]).font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26).contentShape(Circle())
                            .foregroundStyle(on ? Color.onAccent : Color.muted)
                            .background(on ? Color.ember : Color.ink.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if window.days.isEmpty { Text("Choose at least one day").foregroundStyle(Color.ember) }
            }
        }.padding(.vertical, 3)
    }

    private func time(_ key: WritableKeyPath<BlockWindow, Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: window[keyPath: key] / 60, minute: window[keyPath: key] % 60, second: 0, of: .now) ?? .now
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            window[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }
}

private struct AppRow: View {
    let id: String
    let remove: () -> Void

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url?.deletingPathExtension().lastPathComponent ?? id
        HStack(spacing: 10) {
            if let url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22) }
            Text(name)
            Spacer()
            Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("Stop blocking \(name)")
        }
    }
}

private struct AddAppMenu: View {
    @Binding var blocked: [String]

    var body: some View {
        Menu("Add app") {
            ForEach(running, id: \.id) { app in Button(app.name) { add(app.id) } }
            Divider()
            Button("Choose from Applications…", action: choose)
        }.fixedSize()
    }

    private var running: [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .filter { allowed($0.0) }.sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    private func allowed(_ id: String) -> Bool {
        id != Bundle.main.bundleIdentifier && id != "com.apple.finder" && !blocked.contains(id)
    }

    private func add(_ id: String) { if allowed(id) { blocked.append(id) } }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Block"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { if let id = Bundle(url: url)?.bundleIdentifier { add(id) } }
    }
}
