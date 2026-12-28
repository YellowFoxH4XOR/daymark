import AppIntents
import SwiftUI
import SwiftData

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var store: DayStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let store = Self.store else { return }
        HotKeys.shared.apply(store.preferences)
        let clockChanged: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { Self.store?.clockChanged() } }
        let willSleep: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { Self.store?.willSleep() } }
        let didWake: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { Self.store?.didWake() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: willSleep)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: didWake)
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: clockChanged)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store = Self.store else { return .terminateNow }
        // 'why?' is present when macOS itself is logging out, restarting or shutting down.
        let systemExit = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: 0x7768_793F) != nil
        guard systemExit || store.requestExit() else {
            let alert = NSAlert()
            alert.messageText = "Strict mode is on"
            alert.informativeText = "You can quit in \(Int(ceil((store.exitAt ?? store.now).timeIntervalSince(store.now)))) seconds. Try again then, or keep going."
            alert.addButton(withTitle: "Keep going")
            alert.addButton(withTitle: "Wait to quit")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { store.cancelExit() }
            return .terminateCancel
        }
        store.prepareToQuit()
        return .terminateNow
    }
}

@main
@MainActor
struct DaymarkApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let container: ModelContainer?
    private let store: DayStore?
    private let startupError: String?

    init() {
        do {
            // `-storeDirectory <path>` keeps test runs away from the real history.
            let directory = UserDefaults.standard.string(forKey: "storeDirectory").map { URL(filePath: $0, directoryHint: .isDirectory) }
                ?? URL.applicationSupportDirectory.appending(path: "Daymark", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let configuration = ModelConfiguration(url: directory.appending(path: "Daymark.store"), cloudKitDatabase: .none)
            let database = try ModelContainer(for: Interval.self, Preferences.self, configurations: configuration)
            let session = try DayStore(context: database.mainContext, alerts: Alerts(), enforcer: Enforcer(), calendar: CalendarService())
            AppDelegate.store = session
            AppDependencyManager.shared.add(dependency: session)
            container = database
            store = session
            startupError = nil
        } catch {
            container = nil
            store = nil
            startupError = error.localizedDescription
        }
    }

    var body: some Scene {
        Window("Daymark", id: "main") {
            if let store, let container {
                Workspace(store: store).modelContainer(container)
            } else {
                ContentUnavailableView("Couldn’t open Daymark", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(startupError ?? ""))
                    .frame(width: 480, height: 260)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 870, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                OpenPageButton(store: store, page: .settings, title: "Settings…")
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                OpenPageButton(store: store, page: .timer, title: "Show Timer")
                    .keyboardShortcut("1")
                OpenPageButton(store: store, page: .blocking, title: "Show Blocking")
                    .keyboardShortcut("2")
                OpenPageButton(store: store, page: .stats, title: "Show Stats")
                    .keyboardShortcut("3")
                OpenPageButton(store: store, page: .history, title: "Show History")
                    .keyboardShortcut("4")
            }
        }
        MenuBarExtra {
            if let store { MenuPanel(store: store) }
            else { Text(startupError ?? "Storage unavailable") }
        } label: {
            if let store, store.item.active {
                Text("\(Image(systemName: store.item.paused ? "pause.fill" : (store.item.isBreak ? "cup.and.saucer" : "timer"))) \(clockText(store.remaining))")
                    .monospacedDigit()
            } else { Image(systemName: "sun.horizon.fill").accessibilityLabel("Daymark") }
        }
        .menuBarExtraStyle(.window)
    }
}

struct OpenPageButton: View {
    @Environment(\.openWindow) private var openWindow
    let store: DayStore?
    let page: Page
    let title: String

    var body: some View {
        Button(title) {
            store?.page = page
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

struct Workspace: View {
    @Bindable var store: DayStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    Sunrise().frame(width: 33, height: 33)
                    Text("Daymark").font(.system(size: 21, weight: .bold, design: .rounded))
                }.padding(.bottom, 30).padding(.leading, 10)
                ForEach(Page.allCases, id: \.self) { page in
                    Button { store.page = page } label: {
                        HStack(spacing: 11) {
                            Image(systemName: page.icon).frame(width: 19)
                            Text(page.rawValue)
                            Spacer()
                            if page == .timer && store.item.active {
                                Circle().fill(store.item.paused ? Color.secondary : Color.ember).frame(width: 7)
                            }
                        }
                        .font(.system(size: 14, weight: store.page == page ? .semibold : .medium))
                        .padding(.horizontal, 13).frame(height: 40)
                        .contentShape(Rectangle())
                        .background(store.page == page ? Color.paper : .clear, in: RoundedRectangle(cornerRadius: 11))
                    }.buttonStyle(.plain)
                }
                Spacer()
                TodaySummary(goal: store.preferences.goalMinutes).padding(.horizontal, 10).padding(.bottom, 25)
            }
            .padding(.top, 34).padding(.horizontal, 16)
            .frame(width: 194).background(Color.sidebar.ignoresSafeArea())
            Group {
                switch store.page {
                case .timer: TimerPage(store: store)
                case .blocking: BlockingPage(store: store)
                case .stats: StatsPage()
                case .history: HistoryPage(store: store)
                case .settings: SettingsPage(store: store)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: store.preferences.showCalendar ? 1000 : 790, minHeight: 660)
        .foregroundStyle(Color.ink).tint(.ember).background(Color.paper.ignoresSafeArea())
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refresh() } else { store.save() }
        }
        .alert("Daymark", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }
}

extension Color {
    static let ink = adaptive((0.13, 0.17, 0.20), (0.93, 0.92, 0.89))
    static let muted = adaptive((0.39, 0.41, 0.42), (0.65, 0.66, 0.65))
    static let ember = adaptive((0.85, 0.29, 0.12), (0.94, 0.42, 0.22))
    static let pine = adaptive((0.10, 0.42, 0.35), (0.38, 0.74, 0.62))
    static let sidebar = adaptive((0.94, 0.93, 0.90), (0.085, 0.09, 0.10))
    static let paper = adaptive((0.99, 0.985, 0.97), (0.12, 0.125, 0.135))
    static let card = adaptive((1, 1, 1), (0.175, 0.18, 0.19))
    /// Text on top of ember or pine.
    static let onAccent = adaptive((1, 1, 1), (0.09, 0.09, 0.10))
    static let rule = Color.ink.opacity(0.12)
    /// The logo keeps its own colours in both appearances.
    static let navy = Color(red: 0.13, green: 0.17, blue: 0.20)

    private typealias Channels = (red: Double, green: Double, blue: Double)

    private static func adaptive(_ light: Channels, _ dark: Channels) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
        })
    }
}

struct Sunrise: View {
    var body: some View {
        Canvas { context, size in
            let s = size.width / 32
            context.scaleBy(x: s, y: s)
            let base = Path(roundedRect: CGRect(x: 0, y: 0, width: 32, height: 32), cornerRadius: 9)
            context.fill(base, with: .color(.navy))
            context.clip(to: base)
            context.fill(Path(ellipseIn: CGRect(x: 5, y: 6, width: 22, height: 22)), with: .color(Color(red: 1, green: 0.48, blue: 0.23)))
            for y: CGFloat in [17, 21, 25, 28] {
                context.fill(Path(CGRect(x: 0, y: y, width: 32, height: y == 17 ? 2 : 2.5)), with: .color(.navy))
            }
        }
    }
}
