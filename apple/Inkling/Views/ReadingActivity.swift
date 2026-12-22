#if os(iOS)
import InklingCore
import SwiftUI

func readingDuration(_ interval: TimeInterval) -> String {
    let seconds = Int(interval)
    if interval <= 0 { return "0 sec" }
    if seconds == 0 { return "<1 sec" }
    if seconds < 60 { return "\(seconds) sec" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60)h \(minutes % 60)m"
}

private struct ActivityDay: Identifiable {
    let date: Date
    let day: ReadingHistory.Day
    var id: Date { date }

    /// A few seconds on the first day shouldn't look like a full daily goal.
    static func scale(_ days: [Self], goal: Int) -> TimeInterval {
        max(60, Double(goal * 60), days.map(\.day.seconds).max() ?? 0)
    }

    static func week(ending end: Date, history: ReadingHistory, calendar: Calendar) -> [Self] {
        (-6...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: end) else { return nil }
            return Self(date: date, day: history.day(date, calendar: calendar))
        }
    }
}

struct ActivityLink: View {
    @AppStorage("inkling.dailyReadingMinutes") private var goal = 0
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.calendar) private var calendar
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = calendar.startOfDay(for: context.date)
            let days = ActivityDay.week(ending: today, history: shelf.history, calendar: calendar)
            let time = readingDuration(shelf.history.day(today, calendar: calendar).seconds)
            let count = shelf.history.streak(through: today, goalMinutes: goal, calendar: calendar)
            let subtitle = goal > 0 ? "\(time) of \(goal) min today"
                : "\(time) today" + (count > 1 ? " · \(count)-day streak" : "")
            NavigationLink(value: PhoneRoute.destination(.activity)) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Reading activity")
                            .font(.serif(22, weight: .semibold, relativeTo: .title2))
                        Text(shelf.historyUnavailable ? "History unavailable" : subtitle)
                            .font(.inter(14, relativeTo: .subheadline))
                            .foregroundStyle(Color(palette.muted))
                            .monospacedDigit()
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if !typeSize.isAccessibilitySize && !shelf.historyUnavailable {
                        HStack(alignment: .bottom, spacing: 5) {
                            let peak = ActivityDay.scale(days, goal: goal)
                            ForEach(days) { point in
                                Capsule().fill(Color(point.day.seconds > 0 ? palette.progress : palette.hairline))
                                    .frame(width: 7, height: point.day.seconds > 0 ? max(8, 36 * point.day.seconds / peak) : 4)
                            }
                        }
                        .frame(height: 36, alignment: .bottom)
                        .accessibilityHidden(true)
                    }
                    if navigator.isPinned(.activity) {
                        Image(systemName: "pin.fill")
                            .font(.footnote)
                            .foregroundStyle(Color(palette.navigation))
                            .accessibilityLabel("Pinned to tab bar")
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(palette.muted))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color(palette.ink))
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(InklingRowPressStyle())
            .accessibilityIdentifier("profile-activity")
        }
    }
}

/// Seven local calendar days, ending today unless the reader has paged back.
/// A bar is also a day picker. The titles below open at their saved places.
struct ReadingActivity: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("inkling.dailyReadingMinutes") private var goal = 0
    @Namespace private var dayMarker
    @State private var week = 0
    @State private var selected = 6
    @GestureState private var scrubbing = false
    @State private var lastScrub: ContinuousClock.Instant?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = calendar.startOfDay(for: context.date)
            let end = calendar.date(byAdding: .day, value: week * 7, to: today) ?? today
            let days = ActivityDay.week(ending: end, history: shelf.history, calendar: calendar)
            ScrollView {
                if shelf.historyUnavailable {
                    Text("Your reading history couldn’t be opened. The original file is still on this iPhone.")
                        .font(.inter(16, relativeTo: .body))
                        .padding(20)
                } else if let first = days.first, days.indices.contains(selected) {
                    VStack(alignment: .leading, spacing: 0) {
                        dateRange(first.date, end)
                        if goal > 0 {
                            HStack(spacing: 7) {
                                Path { path in
                                    path.move(to: .zero)
                                    path.addLine(to: CGPoint(x: 25, y: 0))
                                }
                                .stroke(style: Self.goalStroke)
                                .frame(width: 25, height: 1)
                                .accessibilityHidden(true)
                                Text("\(goal) min daily goal")
                                    .font(.inter(13, relativeTo: .footnote))
                            }
                            .foregroundStyle(Color(palette.muted))
                            .transition(.opacity)
                        }
                        chart(days)
                            .padding(.top, 12)
                            .animation(reduceMotion ? nil : InklingMotion.snappy, value: goal)
                        weekSummary(days, end: end)
                            .padding(.vertical, 20)
                        Divider().overlay(Color(palette.hairline))
                        detail(days[selected], today: today)
                            .id(days[selected].id)
                            .transition(.opacity)
                            .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.quick, value: days[selected].id)
                        goalPicker
                            .padding(.top, 20)
                        Text(goal == 0 ? "Read for a minute each day to build a streak." : "Your streak counts days that meet your current goal.")
                            .font(.inter(13, relativeTo: .footnote))
                            .foregroundStyle(Color(palette.muted))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Time stays on this iPhone. The timer pauses when you leave the page or after two minutes without interaction.")
                            .font(.inter(13, relativeTo: .footnote))
                            .foregroundStyle(Color(palette.muted))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .animation(reduceMotion ? nil : InklingMotion.quick, value: selected)
                    .animation(reduceMotion ? nil : InklingMotion.snappy, value: week)
                }
            }
            .contentMargins(.bottom, 32, for: .scrollContent)
        }
        .foregroundStyle(Color(palette.ink))
        .background(Color(palette.ground))
        .navigationTitle("Reading activity")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dateRange(_ start: Date, _ end: Date) -> some View {
        HStack(spacing: 0) {
            Text(start..<end, format: .interval.month(.abbreviated).day())
                .font(.serif(23, weight: .semibold, relativeTo: .title2))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { week -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Previous week")
            .accessibilityIdentifier("activity-previous")
            Button { week += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(week == 0)
            .opacity(week == 0 ? 0.3 : 1)
            .accessibilityLabel("Next week")
            .accessibilityIdentifier("activity-next")
        }
        .buttonStyle(InklingPressStyle())
    }

    private static let goalStroke = StrokeStyle(lineWidth: 1, dash: [3, 4])

    private func chart(_ days: [ActivityDay]) -> some View {
        let peak = ActivityDay.scale(days, goal: goal)
        let barHeight: CGFloat = 102
        return GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, point in
                    let active = index == selected
                    let seconds = point.day.seconds
                    Button {
                        // A short slide can also release the button where it
                        // began. Don't let that late tap undo the last crossing.
                        guard !scrubbing else { return }
                        if let lastScrub, lastScrub.duration(to: .now) < .milliseconds(150) { return }
                        selected = index
                    } label: {
                        VStack(spacing: 9) {
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Color(palette.segment))
                                if seconds > 0 {
                                    Capsule()
                                        .fill(Color(palette.progress).opacity(active ? 1 : 0.82))
                                        .frame(height: max(5, barHeight * seconds / peak))
                                        .transition(.opacity)
                                }
                            }
                            .frame(width: 15, height: barHeight)
                            Text(point.date, format: .dateTime.weekday(.narrow))
                                .font(.inter(13, weight: .semibold, relativeTo: .footnote))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(Color(active ? palette.ground : palette.muted))
                                .frame(width: 31, height: 31)
                                .background {
                                    if active {
                                        if reduceMotion {
                                            Circle().fill(Color(palette.navigation))
                                        } else {
                                            Circle().fill(Color(palette.navigation))
                                                .matchedGeometryEffect(id: "day", in: dayMarker)
                                        }
                                    }
                                }
                        }
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 148, alignment: .top)
                        .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityLabel(Text(point.date, format: .dateTime.weekday(.wide).month().day()))
                    .accessibilityValue(readingDuration(seconds))
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("activity-day-\(index)")
                }
            }
            .background(alignment: .top) {
                if goal > 0 {
                    Path { path in
                        let y = barHeight * (1 - Double(goal * 60) / peak)
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                    }
                    .stroke(Color(palette.muted).opacity(0.75), style: Self.goalStroke)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .simultaneousGesture(dayGesture(width: geometry.size.width, count: days.count))
        }
        .frame(height: 148)
        .selectionFeedback(trigger: selected)
    }

    private func dayGesture(width: CGFloat, count: Int) -> some Gesture {
        func select(_ value: DragGesture.Value) {
            guard abs(value.translation.width) > abs(value.translation.height), width > 0 else { return }
            let index = Int(value.location.x / width * CGFloat(count))
            if (0..<count).contains(index), selected != index { selected = index }
        }
        return DragGesture(minimumDistance: 10)
            .updating($scrubbing) { _, active, _ in active = true }
            .onChanged(select)
            .onEnded { value in
                select(value)
                lastScrub = .now
            }
    }

    private func weekSummary(_ days: [ActivityDay], end: Date) -> some View {
        let seconds = days.reduce(0) { $0 + $1.day.seconds }
        let streak = shelf.history.streak(through: end, goalMinutes: goal, calendar: calendar)
        let finished = Set(days.flatMap(\.day.finished)).count
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            metric("Reading time", readingDuration(seconds))
            metric("Streak", "\(streak) \(streak == 1 ? "day" : "days")")
            metric("Finished", "\(finished)")
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.serif(21, weight: .semibold, relativeTo: .title3))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .opacity : .numericText())
            Text(title)
                .font(.inter(13, relativeTo: .footnote))
                .foregroundStyle(Color(palette.muted))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ point: ActivityDay, today: Date) -> some View {
        let items = point.day.byItem.sorted { ($0.value, $0.key) > ($1.value, $1.key) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(point.date == today ? "Today" : point.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.serif(22, weight: .semibold, relativeTo: .title2))
                Spacer()
                if goal > 0 && point.day.seconds >= Double(goal * 60) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(palette.progress))
                        .font(.subheadline)
                        .accessibilityLabel("Daily goal reached")
                }
                Text(readingDuration(point.day.seconds))
                    .font(.inter(15, weight: .medium, relativeTo: .subheadline))
                    .monospacedDigit()
                    .accessibilityIdentifier("activity-time")
            }
            .padding(.top, 20)
            .padding(.bottom, 10)
            if goal > 0 {
                ProgressView(value: min(1, point.day.seconds / Double(goal * 60)))
                    .tint(Color(palette.progress))
                    .accessibilityLabel("Daily reading goal")
                    .padding(.bottom, 12)
            }
            if items.isEmpty {
                Text(point.date == today ? "Time appears here as you read articles and books." : "No reading recorded.")
                    .font(.inter(15, relativeTo: .body))
                    .foregroundStyle(Color(palette.muted))
                    .padding(.vertical, 10)
            } else {
                ForEach(items, id: \.key) { id, seconds in
                    let item = shelf.item(id)
                    InklingRowButton {
                        if let item { navigator.open(item) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: point.day.finished.contains(id) ? "checkmark" : (item?.kind == .article ? "doc.text" : "book.closed"))
                                .frame(width: 20)
                                .foregroundStyle(Color(palette.muted))
                                .accessibilityLabel(point.day.finished.contains(id) ? "Finished" : "")
                            Text(item?.title ?? "Removed item")
                                .font(.serif(17, relativeTo: .body))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(3)
                            Text(readingDuration(seconds))
                                .font(.inter(13, relativeTo: .footnote))
                                .foregroundStyle(Color(palette.muted))
                                .monospacedDigit()
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 48)
                        .contentShape(.rect)
                    }
                    .accessibilityIdentifier("activity-item-\(item?.title ?? id)")
                    .disabled(item == nil)
                }
            }
        }
    }

    private var goalPicker: some View {
        Menu {
            Picker("Daily goal", selection: $goal) {
                Text("Off").tag(0)
                ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
            }
        } label: {
            HStack {
                Text("Daily goal")
                Spacer()
                Text(goal == 0 ? "Off" : "\(goal) min")
                Image(systemName: "chevron.up.chevron.down").font(.footnote)
            }
            .font(.inter(15, weight: .medium, relativeTo: .body))
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .accessibilityIdentifier("reading-goal")
    }
}
#endif
