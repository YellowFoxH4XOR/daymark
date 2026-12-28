import Foundation

struct Backup: Codable {
    static let currentVersion = 1

    struct Session: Codable {
        let isBreak: Bool
        let intention: String
        let category: String
        let notes: String
        let planned: TimeInterval
        let elapsed: TimeInterval
        let startedAt: Date
        let endedAt: Date
        let timedOut: Bool

        init?(_ item: Interval) {
            guard let startedAt = item.startedAt, let endedAt = item.endedAt else { return nil }
            isBreak = item.isBreak
            intention = item.intention
            category = item.category
            notes = item.notes
            planned = item.budget
            elapsed = item.elapsedBeforeRun
            self.startedAt = startedAt
            self.endedAt = max(startedAt, endedAt)
            timedOut = item.timedOut
        }

        var interval: Interval {
            let item = Interval(isBreak: isBreak, minutes: 0)
            item.intention = intention
            item.category = category
            item.notes = notes
            item.budget = planned
            item.elapsedBeforeRun = elapsed
            item.startedAt = startedAt
            // Older files can hold an end before the start.
            item.endedAt = max(startedAt, endedAt)
            item.timedOut = timedOut
            return item
        }

        var plausible: Bool { elapsed >= 0 && planned >= elapsed }
    }

    let version: Int
    let sessions: [Session]

    init(_ history: [Interval]) {
        version = Self.currentVersion
        sessions = history.compactMap(Session.init)
    }

    init(data: Data) throws {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw DayError.notBackup }
        guard header.version <= Self.currentVersion else { throw DayError.newerBackup }
        guard let backup = try? decoder.decode(Backup.self, from: data), backup.sessions.allSatisfy(\.plausible) else {
            throw DayError.notBackup
        }
        self = backup
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
