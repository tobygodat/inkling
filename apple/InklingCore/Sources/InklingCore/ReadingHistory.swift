import Foundation

/// Only local calendar days, library IDs and elapsed times go on disk. A device
/// opening another device's synced place has not itself spent any time reading.
public struct ReadingHistory: Codable, Sendable {
    public struct Day: Codable, Sendable {
        public fileprivate(set) var byItem: [String: TimeInterval] = [:]
        public fileprivate(set) var finished: Set<String> = []
        public var seconds: TimeInterval { byItem.values.reduce(0, +) }
    }

    private var days: [Int: Day] = [:]
    private static let filename = "reading-activity.json"

    public init() {}

    public static func load(from folder: URL) throws -> Self {
        do {
            let data = try Data(contentsOf: folder.appending(path: filename))
            return try JSONDecoder().decode(Self.self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return Self()
        }
    }

    public func save(to folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appending(path: Self.filename), options: .atomic)
    }

    // Keep days on the date they were read, including when the phone travels.
    private func key(_ date: Date, _ calendar: Calendar) -> Int {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    public func day(_ date: Date, calendar: Calendar = .current) -> Day {
        days[key(date, calendar)] ?? Day()
    }

    public func seconds(for item: String) -> TimeInterval {
        days.values.reduce(0) { $0 + ($1.byItem[item] ?? 0) }
    }

    public func streak(through today: Date, goalMinutes: Int = 0, calendar: Calendar = .current) -> Int {
        let threshold = Double(max(1, goalMinutes)) * 60
        // Yesterday's streak stays alive until the end of today.
        var date = calendar.startOfDay(for: today)
        if day(date, calendar: calendar).seconds < threshold {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: date) else { return 0 }
            date = yesterday
        }
        var count = 0
        while day(date, calendar: calendar).seconds >= threshold {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { break }
            date = previous
        }
        return count
    }

    public mutating func finish(_ item: String, on date: Date = .now, calendar: Calendar = .current) {
        days[key(date, calendar), default: Day()].finished.insert(item)
    }

    fileprivate mutating func add(_ item: String, from start: Date, to end: Date, calendar: Calendar) {
        var cursor = start
        while cursor < end, let range = calendar.dateInterval(of: .day, for: cursor) {
            let stop = min(range.end, end)
            guard stop > cursor else { break }
            days[key(cursor, calendar), default: Day()].byItem[item, default: 0] += stop.timeIntervalSince(cursor)
            cursor = stop
        }
    }
}

/// A session exists only while a fully laid-out reader is in the foreground.
/// The monotonic clock measures time. The wall clock only chooses the day.
public struct ReadingSession: Sendable {
    private let item: String
    private var cursor: ContinuousClock.Instant
    private var deadline: ContinuousClock.Instant
    private static let idle: Duration = .seconds(120)

    public init(item: String, now: ContinuousClock.Instant = .now) {
        self.item = item
        cursor = now
        deadline = now + Self.idle
    }

    @discardableResult
    public mutating func record(
        in history: inout ReadingHistory, now: ContinuousClock.Instant = .now,
        date: Date = .now, calendar: Calendar = .current, interacted: Bool = false
    ) -> Bool {
        let stop = min(now, deadline)
        let start = cursor
        cursor = now
        if interacted { deadline = now + Self.idle }
        guard start < stop else { return false }
        func wallTime(_ instant: ContinuousClock.Instant) -> Date {
            let delta = now.duration(to: instant).components
            return date.addingTimeInterval(Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
        }
        history.add(item, from: wallTime(start), to: wallTime(stop), calendar: calendar)
        return true
    }
}
