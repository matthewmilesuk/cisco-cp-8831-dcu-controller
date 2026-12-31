import Foundation
import Testing
@testable import DCUKit

@MainActor @Suite struct CalendarTests {
    /// Thursday 10 September 2026, at the time given, in London
    final class Clock { var now: Date; init(_ now: Date) { self.now = now } }
    static let london: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/London")!; return c }()
    static func at(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date { london.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))! }
    static func event(_ title: String, _ start: Date, minutes: Double = 60, calendar: String = "work") -> CalendarEvent {
        CalendarEvent(id: title, title: title, start: start, end: start.addingTimeInterval(minutes * 60), calendar: calendar)
    }
    static func allDay(_ title: String, day: Int, days: Double = 1) -> CalendarEvent {
        CalendarEvent(id: title, title: title, start: at(0, day: day), end: at(0, day: day).addingTimeInterval(days * 86400 - 1), isAllDay: true, calendar: "days")
    }
    static let usual = [event("Standup", at(9)), event("Lunch", at(12, 30), calendar: "home"), event("Review", at(14)), event("Plumber", at(17), minutes: 0, calendar: "home"),
                        event("Dentist", at(9, 15, day: 11)), allDay("Harvest", day: 10), allDay("Trip", day: 12, days: 2)]

    func start(_ source: PretendCalendar, _ clock: Clock, _ settings: [String: String] = [:]) -> (Plugin, CalendarPlugin) {
        let inside = CalendarPlugin(source: source, calendar: Self.london) { clock.now }, plugin = Plugin(CalendarPlugin.manifest, inside: inside)
        let usual = Dictionary(uniqueKeysWithValues: CalendarPlugin.manifest.settings!.map { ($0.key, $0.initial ?? "") })
        plugin.start(settings: usual.merging(settings) { $1 })
        return (plugin, inside)
    }
    func page(_ plugin: Plugin) -> PageContent? { plugin.pages["next"] }

    @Test func whatIsNext() async throws {
        let clock = Clock(Self.at(12, 5)), (plugin, inside) = start(PretendCalendar(access: .allowed, events: Self.usual), clock)
        try await wait("the page") { page(plugin)?.big == "in 25 min" }
        #expect(page(plugin)?.title == "Lunch" && page(plugin)?.detail == "12:30" && page(plugin)?.keys == ["Earlier", "Later", ""])
        #expect(page(plugin)?.lines == ["All day  Harvest", "14:00  Review", "17:00  Plumber"])
        clock.now = Self.at(12, 34); plugin.refresh("next")
        #expect(page(plugin)?.big == "Now")         // still there for anyone running late
        clock.now = Self.at(12, 36); plugin.hours = "12"; plugin.refresh("next")
        #expect(page(plugin)?.title == "Review" && page(plugin)?.detail == "2:00 pm" && page(plugin)?.big == "in 1 h 24 min")
        plugin.hours = "24"; clock.now = Self.at(18); plugin.refresh("next")
        #expect(page(plugin)?.title == "Dentist" && page(plugin)?.detail == "Fri 09:15" && page(plugin)?.big == "in 15 h 15 min")
        #expect(page(plugin)?.lines == ["All day  Harvest", "Sat  Trip"])
        clock.now = Self.at(8, day: 10)
        #expect(inside.countdown(to: Self.at(8, 1, day: 11)) == "Tomorrow" && inside.countdown(to: Self.at(9, day: 13)) == "in 3 days" && inside.countdown(to: Self.at(10)) == "in 2 h")
        plugin.stop()
        #expect(plugin.status == .off && inside.calendars.isEmpty)
    }

    @Test func threeMoreFitOnTheScreen() {
        let lines = ["12:30  One", "14:00  Two", "17:00  Three"]
        func draw(_ lines: [String]) -> Bitmap { PageRenderer.draw(PageContent(title: "T", big: "in 5 min", lines: lines, isAgenda: true), softKeys: ["Back"]) }
        #expect(draw(lines) != draw(Array(lines.prefix(2))))
    }

    @Test func movingThroughToday() async throws {
        let clock = Clock(Self.at(12, 5)), (plugin, _) = start(PretendCalendar(access: .allowed, events: Self.usual), clock)
        try await wait("the page") { page(plugin)?.title == "Lunch" }
        plugin.press("soft3", on: "next")
        #expect(page(plugin)?.big == "Review" && page(plugin)?.detail == "4 of 5" && page(plugin)?.lines == ["14:00 to 15:00", "Starts in 1 h 55 min"])
        plugin.press("soft3", on: "next"); plugin.press("soft3", on: "next")        // stays on the last
        #expect(page(plugin)?.big == "Plumber" && page(plugin)?.lines?.first == "17:00" && page(plugin)?.keys == ["Earlier", "", "Next"])
        plugin.press("soft4", on: "next")
        #expect(page(plugin)?.title == "Lunch")
        plugin.press("soft2", on: "next")
        #expect(page(plugin)?.big == "Standup" && page(plugin)?.lines?.last == "Finished")
        plugin.press("soft2", on: "next")
        #expect(page(plugin)?.big == "Harvest" && page(plugin)?.keys == ["", "Later", "Next"])
        clock.now = Self.at(12, 7); plugin.refresh("next")      // left alone, it goes back
        #expect(page(plugin)?.title == "Lunch")
        plugin.stop()
    }

    @Test func theSettings() async throws {
        let clock = Clock(Self.at(12, 5)), source = PretendCalendar(access: .allowed, events: Self.usual)
        let (plugin, inside) = start(source, clock, ["hide": "true", "allDay": "false", "skip": "home\ngone"])
        try await wait("the page") { page(plugin)?.big == "in 1 h 55 min" }
        #expect(page(plugin)?.title == "Busy" && page(plugin)?.lines == ["Fri 09:15  Busy"] && inside.calendars.count == 3)
        clock.now = Self.at(13, 56); inside.tick()
        #expect(plugin.alert == "14:00 Busy")
        plugin.stop()
    }

    @Test func aGentleReminder() async throws {
        let clock = Clock(Self.at(12, 24)), (plugin, inside) = start(PretendCalendar(access: .allowed, events: Self.usual), clock)
        var told = 0, rang = false
        plugin.onAlert = { rang = rang || $0; told += 1 }
        try await wait("the page") { page(plugin)?.title == "Lunch" }
        #expect(plugin.alert == nil)
        for minute in 25...30 { clock.now = Self.at(12, minute); inside.tick() }
        try await wait("a second look, five minutes on") { plugin.alert == "12:30 Lunch" }
        #expect(told == 1 && !rang)
        clock.now = Self.at(12, 31); inside.tick()
        try await wait("it to go") { plugin.alert == nil }
        plugin.stop()
        let (quiet, _) = start(PretendCalendar(access: .allowed, events: Self.usual), Clock(Self.at(12, 28)), ["warn": "None"])
        try await wait("the page") { page(quiet)?.title == "Lunch" }
        #expect(quiet.alert == nil)
        quiet.stop()
    }

    @Test func askingAndBeingRefused() async throws {
        let source = PretendCalendar(access: .notAsked, events: Self.usual), clock = Clock(Self.at(12, 5))
        let inside = CalendarPlugin(source: source, calendar: Self.london) { clock.now }, plugin = Plugin(CalendarPlugin.manifest, inside: inside)
        #expect(source.asked == 0)      // not until it is turned on
        plugin.start(settings: [:])
        #expect(source.asked == 1 && page(plugin)?.big == "Waiting")
        source.answer(.refused)
        #expect(page(plugin)?.big == "No access" && inside.access == .refused && plugin.status == .running && source.looks == 0)
        plugin.start(settings: [:])
        #expect(source.asked == 1)      // macOS only asks once, so neither do we
        source.access = .allowed        // changed in System Settings
        inside.tick()
        try await wait("the page") { page(plugin)?.title == "Lunch" }
        source.access = .refused        // and taken away again
        inside.tick()
        #expect(page(plugin)?.big == "No access" && inside.calendars.isEmpty)
        plugin.stop()
        source.answer(.allowed)         // off means off
        try await Task.sleep(for: .milliseconds(50))
        #expect(source.looks == 1 && page(plugin) == nil)
    }

    @Test func changesAndNothingAtAll() async throws {
        let source = PretendCalendar(access: .allowed), clock = Clock(Self.at(12, 5)), (plugin, inside) = start(source, clock)
        try await wait("an empty page") { page(plugin)?.big == "Nothing soon" }
        #expect(page(plugin)?.keys == ["", "", ""])
        for key in ["soft2", "soft3", "soft4", "5"] { plugin.press(key, on: "next") }
        source.all = [Self.event("  New\n thing ", Self.at(13)), Self.event("", Self.at(15))]
        source.onChange()
        try await wait("the new one") { page(plugin)?.title == "New thing" }
        #expect(page(plugin)?.lines == ["15:00  No title"])
        clock.now = Self.at(0, 1, day: 11); inside.tick()       // a new day
        try await wait("nothing left") { page(plugin)?.big == "Nothing soon" }
        plugin.stop()
    }
}
