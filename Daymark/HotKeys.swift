import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Stored as "<key code> <Carbon modifiers> <key name>".
struct HotKey: Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String

    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
    ]
    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    init?(_ text: String) {
        let parts = text.split(separator: " ", maxSplits: 2)
        guard parts.count == 3, let code = UInt32(parts[0]), let modifiers = UInt32(parts[1]) else { return nil }
        self.code = code
        self.modifiers = modifiers
        key = String(parts[2])
    }

    /// Refuses combinations that would take over typing or common commands such as ⌘C in every app.
    init?(code: Int, flags: NSEvent.ModifierFlags, characters: String?) {
        let pairs: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        let held = pairs.filter { flags.contains($0.0) }
        let safe = held.count >= 2 && !flags.isDisjoint(with: [.control, .command])
        guard safe || Self.functionKeys[code] != nil,
              let key = Self.functionKeys[code] ?? Self.named[code] ?? characters?.uppercased(),
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.code = UInt32(code)
        modifiers = UInt32(held.reduce(0) { $0 | $1.1 })
        self.key = key
    }

    var text: String { "\(code) \(modifiers) \(key)" }
    var label: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
    func collides(with other: HotKey?) -> Bool { other?.code == code && other?.modifiers == modifiers }
}

@MainActor @Observable
final class HotKeys {
    enum Action: UInt32, CaseIterable {
        case toggle = 1, finish, show

        var title: String {
            switch self {
            case .toggle: "Start, pause or resume"
            case .finish: "Finish"
            case .show: "Show Daymark"
            }
        }
        var setting: ReferenceWritableKeyPath<Preferences, String> {
            switch self {
            case .toggle: \.toggleHotKey
            case .finish: \.finishHotKey
            case .show: \.showHotKey
            }
        }
    }

    static let shared = HotKeys()
    private(set) var failed: Set<Action> = []
    @ObservationIgnored private var registered: [EventHotKeyRef] = []
    @ObservationIgnored private var handler: EventHandlerRef?

    func apply(_ preferences: Preferences) {
        suspend()
        installHandler()
        failed = Set(Action.allCases.filter { action in
            guard let key = HotKey(preferences[keyPath: action.setting]) else { return false }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4461_794D, id: action.rawValue)
            let status = RegisterEventHotKey(key.code, key.modifiers, id, GetEventDispatcherTarget(), 0, &reference)
            guard status == noErr, let reference else { return true }
            registered.append(reference)
            return false
        })
    }

    func suspend() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
    }

    private func installHandler() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let action = Action(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotKeys.shared.perform(action) }
            return noErr
        }, 1, &kind, nil, &handler)
    }

    private func perform(_ action: Action) {
        guard let store = AppDelegate.store else { return }
        switch action {
        case .show:
            // Reopening is what a Dock click does, so it also brings back a closed window.
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        case .toggle:
            store.primary()
            if store.item.active {
                Banner.shared.show(store.item.paused ? "\(store.phase) paused" : "\(store.phase) running",
                                   detail: "\(clockText(store.remaining)) left")
            } else { showResult(store) }
        case .finish:
            store.refresh()
            guard store.item.active else {
                Banner.shared.show("Nothing is running", detail: "Start a session first.")
                return
            }
            store.finish()
            if store.item.active, let exitAt = store.exitAt {
                let seconds = Int(ceil(exitAt.timeIntervalSince(store.now)))
                Banner.shared.show("Strict mode is on", detail: "You can finish in \(seconds)s. Press the shortcut again then.")
            } else { showResult(store) }
        }
    }

    private func showResult(_ store: DayStore) {
        Banner.shared.show(store.message ?? "Daymark", detail: "Next: \(store.phase.lowercased()), \(clockText(store.remaining))")
    }
}

struct HotKeySection: View {
    let store: DayStore
    @State private var recording: HotKeys.Action?
    @State private var monitor: Any?

    var body: some View {
        Section {
            ForEach(HotKeys.Action.allCases, id: \.self) { action in
                LabeledContent {
                    let label = HotKey(store.preferences[keyPath: action.setting])?.label
                    Button(recording == action ? "Press keys…" : label ?? "None") {
                        if recording == action { stop() } else { record(action) }
                    }.accessibilityLabel("\(action.title) shortcut, \(label ?? "none")")
                } label: {
                    Text(action.title)
                    if HotKeys.shared.failed.contains(action) { Text("macOS didn’t accept this shortcut. Try another.") }
                }
            }
        } header: { Text("Keyboard shortcuts") } footer: {
            Text("These work in every app while Daymark is open. Click one to change it, then press Delete to remove it or Esc to cancel. Use at least two modifier keys, including ⌃ or ⌘.")
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private func record(_ action: HotKeys.Action) {
        stop()
        recording = action
        // A registered shortcut never reaches the window, so it couldn't be recorded again.
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            capture(event, for: action)
            return nil
        }
    }

    private func capture(_ event: NSEvent, for action: HotKeys.Action) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let code = Int(event.keyCode)
        if flags.isEmpty && code == kVK_Escape { return stop() }
        if flags.isEmpty && code == kVK_Delete {
            store.preferences[keyPath: action.setting] = ""
        } else {
            guard let key = HotKey(code: code, flags: flags, characters: event.characters(byApplyingModifiers: [])) else {
                NSSound.beep()
                return
            }
            for other in HotKeys.Action.allCases where key.collides(with: HotKey(store.preferences[keyPath: other.setting])) {
                store.preferences[keyPath: other.setting] = ""
            }
            store.preferences[keyPath: action.setting] = key.text
        }
        store.save()
        stop()
    }

    private func stop() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        HotKeys.shared.apply(store.preferences)
    }
}
