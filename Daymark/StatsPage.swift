import Charts
import SwiftData
import SwiftUI

struct FocusStats {
    struct Day: Identifiable {
        let id: Date
        var seconds: TimeInterval
    }
    struct Category: Identifiable {
        let id: String
        let seconds: TimeInterval
    }

    let days: [Day]
    let categories: [Category]
    let sessions: Int
    let streak: Int
    var total: TimeInterval { days.reduce(0) { $0 + $1.seconds } }

    /// `history` holds finished focus intervals. Each counts toward the day it ended, as in History.
    init(_ history: [Interval], days count: Int, now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: today) ?? today }
        let byDay = Dictionary(grouping: history) { calendar.startOfDay(for: $0.endedAt ?? .distantPast) }
        let range = (0..<count).reversed().map(day)
        days = range.map { date in Day(id: date, seconds: (byDay[date] ?? []).reduce(0) { $0 + $1.elapsedBeforeRun }) }
        let recent = range.flatMap { byDay[$0] ?? [] }
        sessions = recent.count
        categories = Dictionary(grouping: recent) { $0.category.isEmpty ? "No category" : $0.category }
            .map { Category(id: $0.key, seconds: $0.value.reduce(0) { $0 + $1.elapsedBeforeRun }) }
            .sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
        func counts(_ offset: Int) -> Bool { byDay[day(offset)]?.contains(where: \.countsTowardProgress) == true }
        // A day still in progress doesn't break the streak.
        var offset = counts(0) ? 0 : 1
        let first = offset
        while counts(offset) { offset += 1 }
        streak = offset - first
    }
}

struct StatsPage: View {
    @Query(filter: #Predicate<Interval> { $0.endedAt != nil && !$0.isBreak }) private var history: [Interval]
    @State private var range = 7

    var body: some View {
        let stats = FocusStats(history, days: range, now: .now)
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text("Stats").font(.largeTitle.bold())
                Spacer()
                Picker("Range", selection: $range) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if stats.sessions == 0 {
                ContentUnavailableView("No focus in the last \(range) days", systemImage: "chart.bar",
                                       description: Text("Finish a focus session to see it here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 40) {
                    figure(durationText(stats.total), "focused")
                    figure("\(stats.sessions)", stats.sessions == 1 ? "session" : "sessions")
                    figure("\(stats.streak)", "day streak")
                }
                Chart(stats.days) { day in
                    BarMark(x: .value("Day", day.id, unit: .day), y: .value("Minutes", day.seconds / 60))
                        .foregroundStyle(Color.ember).cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : 5)) { _ in
                        AxisValueLabel(format: range == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated),
                                       centered: range == 7)
                    }
                }
                .chartYAxisLabel("Minutes")
                .frame(minHeight: 180, maxHeight: 260)
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(stats.categories) { category in
                            HStack {
                                Text(category.id)
                                Spacer()
                                Text(durationText(category.seconds)).monospacedDigit().fontWeight(.semibold)
                            }
                            Divider()
                        }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(.horizontal, 34).padding(.top, 30)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .semibold, design: .rounded))
            Text(label).foregroundStyle(Color.muted)
        }
    }
}
