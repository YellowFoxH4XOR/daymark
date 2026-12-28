import SwiftUI
import SwiftData

struct TimerPage: View {
    let store: DayStore
    @State private var showNotes = false
    @Query(filter: #Predicate<Interval> { $0.category != "" && $0.endedAt != nil }, sort: \Interval.endedAt, order: .reverse)
    private var categorized: [Interval]

    private var categories: [String] {
        var seen: Set<String> = []
        return (categorized.map(\.category) + ["Work", "Study", "Personal"]).filter { seen.insert($0).inserted }
    }

    var body: some View {
        HStack(spacing: 0) {
            timer.frame(maxWidth: .infinity)
            if store.preferences.showCalendar, let calendar = store.calendar {
                Divider().ignoresSafeArea()
                AgendaColumn(calendar: calendar).frame(width: 215)
            }
        }
    }

    private var timer: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Date.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                BlockingStatus(store: store)
            }.frame(height: 24).padding(.top, 18).padding(.horizontal, 32)
            Spacer(minLength: 9)
            HStack(spacing: 2) {
                ForEach([false, true], id: \.self) { rest in
                    let selected = store.item.isBreak == rest
                    Button { store.selectBreak(rest) } label: {
                        Label(rest ? "Break" : "Focus", systemImage: rest ? "cup.and.saucer" : "scope")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 105, height: 32).contentShape(Capsule())
                            .background(selected ? Color.card : .clear, in: Capsule())
                            .foregroundStyle(selected ? Color.ink : Color.muted)
                    }.buttonStyle(.plain).disabled(store.item.active && !selected)
                }
            }.padding(4).background(Color.sidebar, in: Capsule())
            Spacer(minLength: 15)
            HStack(spacing: 30) {
                AdjustButton(store: store, amount: -5)
                Dial(store: store)
                AdjustButton(store: store, amount: 5)
            }
            Spacer(minLength: 15)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.line").foregroundStyle(Color.muted)
                    TextField(store.item.isBreak ? "Plan your break" : "What are you focusing on?", text: field(\.intention))
                        .textFieldStyle(.plain).font(.system(size: 15, weight: .medium))
                    Button { showNotes.toggle() } label: {
                        Image(systemName: store.item.notes.isEmpty ? "note.text.badge.plus" : "note.text")
                            .foregroundStyle(showNotes ? Color.ember : Color.muted).frame(width: 24, height: 26)
                    }.buttonStyle(.plain).help("Toggle notes").accessibilityLabel("Toggle notes")
                }.frame(height: 47)
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "tag").foregroundStyle(Color.muted)
                    TextField("Category", text: field(\.category)).textFieldStyle(.plain)
                    Menu {
                        ForEach(categories, id: \.self) { name in Button(name) { field(\.category).wrappedValue = name } }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Choose category")
                }.frame(height: 39)
                if showNotes {
                    Divider()
                    TextField("Session notes", text: field(\.notes), axis: .vertical)
                        .lineLimit(2, reservesSpace: true).textFieldStyle(.plain).padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 15).background(Color.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.rule))
            .frame(maxWidth: 430)
            Spacer(minLength: 16)
            TimerActions(store: store)
            Spacer(minLength: 16)
        }
    }

    private func field(_ key: ReferenceWritableKeyPath<Interval, String>) -> Binding<String> {
        let entry = store.item
        return Binding(get: { entry[keyPath: key] }, set: { text in
            entry[keyPath: key] = text
            if entry.active { store.save() }
        })
    }
}

struct BlockingStatus: View {
    let store: DayStore
    var compact = false

    private var failing: [String] {
        guard store.policy?.sites != nil, let problems = store.enforcer?.problems else { return [] }
        return Browser.allCases.filter { problems[$0] != nil }.map(\.name)
    }

    var body: some View {
        let failing = self.failing
        if let until = store.snoozedUntil {
            Label("Blocking resumes at \(until.formatted(date: .omitted, time: .shortened))", systemImage: "hand.raised.slash")
                .foregroundStyle(.secondary)
        } else if store.policy != nil {
            if failing.isEmpty {
                HStack(spacing: 12) {
                    Label(store.scheduled && !store.focusing ? "Blocking on schedule" : "Blocking on", systemImage: "hand.raised.fill")
                        .fontWeight(.medium)
                    snooze
                }
            } else if compact {
                VStack(spacing: 8) {
                    warning(failing.formatted()).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        OpenPageButton(store: store, page: .blocking, title: "Open Blocking").buttonStyle(.link)
                        snooze
                    }
                }
            } else {
                HStack(spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        warning(failing.formatted())
                        warning("\(failing.count) browsers")
                    }.lineLimit(1).help(failing.formatted())
                    OpenPageButton(store: store, page: .blocking, title: "Fix").buttonStyle(.link)
                    snooze
                }
            }
        }
    }

    @ViewBuilder private var snooze: some View {
        if !store.strictActive {
            Button("Snooze 3 min") { store.snooze() }.buttonStyle(.link)
        }
    }

    private func warning(_ browsers: String) -> some View {
        Label("Websites aren’t blocked in \(browsers)", systemImage: "exclamationmark.triangle.fill")
            .fontWeight(.medium).foregroundStyle(Color.ember)
    }
}

/// Follows a pointer around the dial, where one full turn is an hour. Crossing twelve o'clock keeps counting.
struct DialDrag {
    private(set) var minutes: Double
    private var angle: Double
    let range: ClosedRange<Int>

    init(minutes: Double, angle: Double, range: ClosedRange<Int>) {
        self.minutes = minutes
        self.angle = angle
        self.range = range
    }

    mutating func move(to next: Double) -> Int {
        let turn = 2 * Double.pi
        var change = next - angle
        change -= (change / turn).rounded() * turn
        angle = next
        minutes = min(max(minutes + change / turn * 60, Double(range.lowerBound)), Double(range.upperBound))
        return Int(minutes.rounded())
    }
}

struct Dial: View {
    private static let size: CGFloat = 254
    private static let radius = size / 2 - 5
    let store: DayStore
    @State private var drag: DialDrag?
    @State private var target: Interval?
    @State private var dragged: Int?

    /// The minutes being dragged to, as long as the interval they belong to is still current.
    private var preview: Int? { target === store.item ? dragged : nil }

    var body: some View {
        let item = store.item
        let tint = item.isBreak ? Color.pine : Color.ember
        let shown = preview.map { $0 * 60 } ?? store.remaining
        let hours = Double(shown) / 3600
        let arc = hours - max(0, ceil(hours) - 1)
        ZStack {
            Circle().stroke(Color.sidebar, lineWidth: 9)
            if hours > 1 { Circle().stroke(tint.opacity(0.35), lineWidth: 9) }
            Circle().trim(from: 0, to: arc)
                .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().fill(Color.card).overlay(Circle().stroke(tint, lineWidth: 3)).frame(width: 19, height: 19)
                .offset(y: -Self.radius).rotationEffect(.degrees(arc * 360))
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                for tick in 0..<60 {
                    let major = tick % 5 == 0
                    let rect = CGRect(x: -0.75, y: -size.height / 2 + 12, width: 1.5, height: major ? 8 : 4)
                    context.fill(Path(rect), with: .color(.ink.opacity(major ? 0.42 : 0.15)))
                    context.rotate(by: .degrees(6))
                }
            }
            VStack(spacing: 6) {
                Text(item.paused ? "PAUSED" : (item.active ? store.phase.uppercased() : (store.longBreak ? "LONG BREAK" : "READY")))
                    .font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(tint)
                Text(clockText(shown)).font(.system(size: 54, weight: .medium, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).frame(width: 193)
                Group {
                    if let end = item.deadline {
                        let until = preview == nil ? end : store.now.addingTimeInterval(Double(shown))
                        Text("Until \(until.formatted(date: .omitted, time: .shortened))")
                    } else if item.paused { Text("On hold") }
                    else { Text(shown == 60 ? "1 minute" : "\(shown / 60) minutes") }
                }.foregroundStyle(Color.muted).font(.system(size: 13, weight: .medium))
            }
        }
        .padding(5).frame(width: Self.size, height: Self.size).contentShape(Circle().inset(by: -6))
        .gesture(DragGesture(minimumDistance: 1).onChanged(follow).onEnded { _ in
            if let target, let dragged { store.setRemaining(dragged, of: target) }
            drag = nil
            target = nil
            dragged = nil
        })
        .help("Drag the ring to change the time")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.active ? "\(store.phase) time left" : "\(store.phase) length")
        .accessibilityValue(clockText(shown))
        .accessibilityAdjustableAction { direction in
            store.setRemaining((store.remaining + 59) / 60 + (direction == .increment ? 1 : -1), of: item)
        }
    }

    private func follow(_ value: DragGesture.Value) {
        func offset(_ point: CGPoint) -> CGVector { CGVector(dx: point.x - Self.size / 2, dy: point.y - Self.size / 2) }
        if drag == nil {
            let start = offset(value.startLocation)
            guard hypot(start.dx, start.dy) > Self.radius - 24 else { return }
            target = store.item
            drag = DialDrag(minutes: Double(store.remaining) / 60, angle: atan2(start.dy, start.dx), range: store.dialRange)
        }
        let point = offset(value.location)
        dragged = drag?.move(to: atan2(point.dy, point.dx))
    }
}

struct AdjustButton: View {
    let store: DayStore
    let amount: Int
    var body: some View {
        Button { store.adjust(amount) } label: {
            Text(amount < 0 ? "−5" : "+5").font(.system(size: 15, weight: .medium, design: .rounded))
                .frame(width: 46, height: 46).background(Color.ink.opacity(0.055), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).disabled(!store.canAdjust(amount))
            .help(amount < 0 ? "Remove five minutes" : "Add five minutes")
    }
}

struct TimerActions: View {
    let store: DayStore
    var compact = false
    @State private var confirmDiscard = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Button { store.primary() } label: {
                    Label(store.primaryTitle, systemImage: store.item.runningSince == nil ? "play.fill" : "pause.fill")
                        .frame(width: compact ? 115 : 195, height: compact ? 36 : 44)
                        .foregroundStyle(Color.onAccent).background(store.item.isBreak ? Color.pine : Color.ember, in: Capsule())
                        .contentShape(Capsule())
                }.keyboardShortcut(.return, modifiers: .command)
                if store.item.active {
                    Button { store.finish() } label: {
                        Label("Finish", systemImage: "checkmark").frame(width: compact ? 96 : 125, height: compact ? 36 : 44)
                            .background(Color.primary.opacity(0.08), in: Capsule()).contentShape(Capsule())
                    }
                }
            }.buttonStyle(.plain).font(.system(size: compact ? 13 : 15, weight: .semibold))
            if let exitAt = store.exitAt, !store.exitUnlocked {
                HStack(spacing: 10) {
                    Text("You can end early in \(Int(ceil(exitAt.timeIntervalSince(store.now))))s").monospacedDigit()
                    Button("Keep going") { store.cancelExit() }.buttonStyle(.link)
                }
            } else if store.item.active {
                Button("Abandon") { if store.requestExit() { confirmDiscard = true } }
                    .buttonStyle(.plain).foregroundStyle(Color.secondary)
                    .confirmationDialog("Discard this interval without saving it?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("Abandon", role: .destructive) { store.abandon() }
                        Button("Cancel", role: .cancel) {}
                    }
            } else if let message = store.message {
                Text(message).foregroundStyle(Color.pine).fontWeight(.medium)
            } else if !compact {
                Text("⌘ Return to start").font(.caption).foregroundStyle(Color.muted)
            }
        }
    }
}

struct MenuPanel: View {
    let store: DayStore
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Sunrise().frame(width: 22, height: 22)
                Text(store.phase).font(.headline)
                Spacer()
                if !store.item.active {
                    Button(store.item.isBreak ? "Switch to focus" : "Switch to break") { store.selectBreak(!store.item.isBreak) }
                        .buttonStyle(.link)
                } else { Text(store.item.paused ? "Paused" : "Running").foregroundStyle(.secondary) }
            }
            if !store.item.intention.isEmpty { Text(store.item.title).lineLimit(2) }
            HStack {
                AdjustButton(store: store, amount: -5)
                Text(clockText(store.remaining)).font(.system(size: 31, weight: .medium, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity)
                AdjustButton(store: store, amount: 5)
            }
            TimerActions(store: store, compact: true)
            BlockingStatus(store: store, compact: true)
            Divider()
            HStack {
                OpenPageButton(store: store, page: .timer, title: "Open Daymark")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.buttonStyle(.plain)
        }.padding(17).frame(width: 294)
    }
}
