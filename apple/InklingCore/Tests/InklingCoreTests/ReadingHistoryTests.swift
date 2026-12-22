import Foundation
import Testing
@testable import InklingCore

@Test func readingCountsOnlyActiveIntervalsAcrossLocalMidnightAndRelaunch() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
    let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 59)))
    let morning = night.addingTimeInterval(600)
    let start = ContinuousClock.now
    var history = try ReadingHistory.load(from: folder)
    var session = ReadingSession(item: "book", now: start)
    session.record(in: &history, now: start + .seconds(40), date: night.addingTimeInterval(40), calendar: calendar)
    #expect(history.streak(through: night, calendar: calendar) == 0, "A brief open does not earn a day")
    // Checkpointing is not a touch. Leaving the page unattended for ten minutes earns at most two.
    session.record(in: &history, now: start + .seconds(600), date: morning, calendar: calendar, interacted: true)
    #expect(history.day(night, calendar: calendar).seconds == 60)
    #expect(history.day(morning, calendar: calendar).seconds == 60)
    session.record(in: &history, now: start + .seconds(615), date: morning.addingTimeInterval(15), calendar: calendar)
    history.finish("book", on: morning, calendar: calendar)
    history.finish("book", on: morning, calendar: calendar)
    try history.save(to: folder)

    var again = try ReadingHistory.load(from: folder)
    #expect(again.day(morning, calendar: calendar).byItem["book"] == 75)
    #expect(again.day(morning, calendar: calendar).finished == ["book"])
    #expect(again.streak(through: morning, calendar: calendar) == 2)
    var other = ReadingSession(item: "article", now: start + .seconds(950))
    other.record(in: &again, now: start + .seconds(980), date: morning.addingTimeInterval(380), calendar: calendar)
    #expect(again.day(morning, calendar: calendar).seconds == 105)
    #expect(again.streak(through: morning, goalMinutes: 2, calendar: calendar) == 0)
    other.record(in: &again, now: start + .seconds(995), date: morning.addingTimeInterval(395), calendar: calendar)
    #expect(again.streak(through: morning, goalMinutes: 2, calendar: calendar) == 1)
    let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: morning))
    other.record(in: &again, now: start + .seconds(999), date: tomorrow, calendar: calendar)
    #expect(again.streak(through: tomorrow, goalMinutes: 2, calendar: calendar) == 1)
    #expect(again.streak(through: tomorrow, calendar: calendar) == 2)
    #expect(again.streak(through: tomorrow.addingTimeInterval(86_400), calendar: calendar) == 0)
}
