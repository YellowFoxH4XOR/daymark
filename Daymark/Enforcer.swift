import AppKit
import SwiftUI

struct SiteRules: Equatable {
    struct Rule: Equatable {
        let host: String
        let path: String

        init?(_ line: String) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard let parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
                  var host = parts.encodedHost?.lowercased() else { return nil }
            for prefix in ["*.", "www."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
            guard host == "localhost" || (host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".")) else { return nil }
            self.host = host
            var path = parts.path.lowercased()
            while path.hasSuffix("/") { path.removeLast() }
            self.path = path
        }

        func matches(host other: String, path otherPath: String) -> Bool {
            (other == host || other.hasSuffix("." + host))
                && (path.isEmpty || otherPath == path || otherPath.hasPrefix(path + "/"))
        }
    }

    let rules: [Rule]
    let allowOnly: Bool

    init(_ text: String, allowOnly: Bool) {
        rules = Self.lines(text).compactMap(Rule.init)
        self.allowOnly = allowOnly
    }

    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// An empty list blocks nothing, even in allow-only mode, so an unfinished setup can't cut off the whole web.
    func blocks(_ address: String) -> Bool {
        guard !rules.isEmpty, let parts = URLComponents(string: address),
              ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.encodedHost?.lowercased() else { return false }
        let path = parts.path.lowercased()
        return rules.contains { $0.matches(host: host, path: path) } != allowOnly
    }
}

struct BlockPolicy: Equatable {
    var apps: Set<String> = []
    var sites: SiteRules?
}

struct CommandError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

enum Command {
    static func run(_ tool: String, _ arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe(), errors = Pipe()
                process.executableURL = URL(filePath: tool)
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = errors
                do {
                    try process.run()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    let failure = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: String(decoding: data, as: UTF8.self))
                    } else {
                        let text = String(decoding: failure, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        continuation.resume(throwing: CommandError(text: text))
                    }
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

enum Browser: String, CaseIterable {
    case safari = "com.apple.Safari"
    case chrome = "com.google.Chrome"
    case arc = "company.thebrowser.Browser"
    case brave = "com.brave.Browser"
    case edge = "com.microsoft.edgemac"
    case vivaldi = "com.vivaldi.Vivaldi"

    var name: String {
        switch self {
        case .safari: "Safari"
        case .chrome: "Chrome"
        case .arc: "Arc"
        case .brave: "Brave"
        case .edge: "Edge"
        case .vivaldi: "Vivaldi"
        }
    }

    func openAddresses() async throws -> [String] {
        let output = try await Command.run("/usr/bin/osascript", ["-e", """
        on run
            set dmResult to {}
            with timeout of 5 seconds
                tell application id "\(rawValue)"
                    repeat with dmWindow in windows
                        try
                            set dmResult to dmResult & (URL of tabs of dmWindow)
                        end try
                    end repeat
                end tell
            end timeout
            set AppleScript's text item delimiters to linefeed
            return dmResult as text
        end run
        """])
        return output.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Matches by address instead of tab position, so tabs moved since the scan are never redirected by mistake.
    func redirect(_ addresses: Set<String>, to page: URL) async throws {
        _ = try await Command.run("/usr/bin/osascript", ["-e", """
        on run dmArguments
            set dmPage to item 1 of dmArguments
            set dmBlocked to rest of dmArguments
            with timeout of 5 seconds
                tell application id "\(rawValue)"
                    repeat with dmWindow in windows
                        try
                            repeat with dmTab in tabs of dmWindow
                                set dmAddress to (URL of dmTab) as text
                                if dmBlocked contains {dmAddress} then set URL of dmTab to dmPage
                            end repeat
                        end try
                    end repeat
                end tell
            end timeout
        end run
        """, page.absoluteString] + addresses)
    }
}

@MainActor @Observable
final class Enforcer {
    private(set) var problems: [Browser: String] = [:]
    @ObservationIgnored private var policy: BlockPolicy?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var scanning: Set<Browser> = []

    func apply(_ next: BlockPolicy?) {
        guard next != policy else { return }
        policy = next
        problems = problems.filter { next?.sites != nil && next?.apps.contains($0.key.rawValue) == false }
        guard let next else {
            timer?.invalidate()
            timer = nil
            if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            observer = nil
            return
        }
        if observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { if let app { self?.check(app) } }
            }
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.recheckProblems()
                    if let app = NSWorkspace.shared.frontmostApplication { self?.check(app) }
                }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        for app in NSWorkspace.shared.runningApplications {
            if next.apps.contains(app.bundleIdentifier ?? "") {
                if app.isActive { check(app) } else { app.hide() }
            } else { scan(app) }
        }
    }

    /// Clears a warning once its browser quits or access is granted, even while that browser stays in the background.
    private func recheckProblems() {
        for browser in problems.keys {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser.rawValue).first {
                scan(app)
            } else { problems[browser] = nil }
        }
    }

    private func check(_ app: NSRunningApplication) {
        guard let policy, let id = app.bundleIdentifier else { return }
        if policy.apps.contains(id) {
            app.hide()
            Banner.shared.show("\(app.localizedName ?? "This app") is blocked", detail: "It’s hidden, not closed.", icon: app.icon)
        } else { scan(app) }
    }

    private func scan(_ app: NSRunningApplication) {
        guard let rules = policy?.sites, let browser = Browser(rawValue: app.bundleIdentifier ?? ""),
              let page = Bundle.main.url(forResource: "Blocked", withExtension: "html"),
              scanning.insert(browser).inserted else { return }
        Task {
            defer { scanning.remove(browser) }
            do {
                let blocked = Set(try await browser.openAddresses().filter(rules.blocks))
                if problems[browser] != nil { problems[browser] = nil }
                // Focus may have ended while the browser was answering.
                guard !blocked.isEmpty, policy?.sites == rules else { return }
                try await browser.redirect(blocked, to: page)
            } catch {
                guard !app.isTerminated, let policy, policy.sites != nil, !policy.apps.contains(browser.rawValue) else { return }
                problems[browser] = error.localizedDescription.contains("-1743")
                    ? "Daymark isn’t allowed to control \(browser.name)."
                    : "\(browser.name) didn’t respond to the last check."
            }
        }
    }
}
