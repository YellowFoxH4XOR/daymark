import EventKit
import SwiftUI

@MainActor @Observable
final class CalendarService {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: Color
    }
    struct Destination: Identifiable {
        let id: String
        let title: String
    }

    private(set) var entries: [Entry] = []
    private(set) var destinations: [Destination] = []
    private(set) var allowed = false
    @ObservationIgnored private let events = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    func requestAccess() async throws -> Bool {
        let granted = try await events.requestFullAccessToEvents()
        reload()
        return granted
    }

    func reload(at date: Date = .now) {
        allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard allowed else {
            entries = []
            destinations = []
            return
        }
        destinations = events.calendars(for: .event).filter(\.allowsContentModifications)
            .map { Destination(id: $0.calendarIdentifier, title: "\($0.title) (\($0.source.title))") }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        let day = Calendar.current.startOfDay(for: date)
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return }
        entries = events.events(matching: events.predicateForEvents(withStart: day, end: tomorrow, calendars: nil))
            .filter { $0.status != .canceled }
            .map { event in
                Entry(id: "\(event.calendarItemIdentifier) \(event.startDate.timeIntervalSinceReferenceDate)",
                      title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                      allDay: event.isAllDay, color: Color(cgColor: event.calendar.cgColor))
            }
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    func add(_ item: Interval, to destination: String) throws {
        guard let calendar = events.calendar(withIdentifier: destination) else { throw DayError.calendarMissing }
        let event = EKEvent(eventStore: events)
        event.calendar = calendar
        event.title = item.title
        event.startDate = item.startedAt
        event.endDate = item.endedAt
        event.notes = (["\(durationText(item.elapsedBeforeRun)) focused in Daymark"] + [item.category, item.notes].filter { !$0.isEmpty })
            .joined(separator: "\n")
        try events.save(event, span: .thisEvent)
    }
}

struct AgendaColumn: View {
    let calendar: CalendarService

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            // The timeline's own date lags by up to a minute when the events change in between.
            let now = Date.now
            let left = calendar.entries.filter { $0.allDay || $0.end > now }
            VStack(alignment: .leading, spacing: 16) {
                Text("Rest of today").font(.system(size: 14, weight: .semibold))
                if !calendar.allowed {
                    Text("Daymark can’t read your calendar.").foregroundStyle(Color.muted)
                    CalendarAccessLink()
                } else if left.isEmpty {
                    Text("Nothing else on your calendar.").foregroundStyle(Color.muted)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(left) { entry in
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2).fill(entry.color).frame(width: 4)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).fontWeight(.medium).lineLimit(2)
                                        Text(when(entry, now: now)).font(.system(size: 12)).foregroundStyle(Color.muted)
                                    }
                                }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: timeline.date, initial: true) { _, date in calendar.reload(at: date) }
        }
        .padding(.top, 20).padding(.horizontal, 18)
    }

    private func when(_ entry: CalendarService.Entry, now: Date) -> String {
        if entry.allDay { return "All day" }
        let end = entry.end.formatted(date: .omitted, time: .shortened)
        return entry.start <= now ? "Now, until \(end)" : "\(entry.start.formatted(date: .omitted, time: .shortened)) to \(end)"
    }
}

struct CalendarAccessLink: View {
    var body: some View {
        Link("Open Calendar privacy settings",
             destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            .foregroundStyle(Color.ember).multilineTextAlignment(.leading)
    }
}
