import Foundation
import Observation

public struct CalendarEvent: Equatable, Sendable {
    public var id: String, title: String, start: Date, end: Date, isAllDay: Bool, calendar: String
    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, calendar: String) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay; self.calendar = calendar
    }
}

public struct CalendarName: Equatable, Identifiable, Sendable {
    public var id: String, name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public enum CalendarAccess: Sendable { case notAsked, allowed, refused }

/// Where events come from: the Mac's calendars, or made-up ones
@MainActor public protocol CalendarSource: AnyObject {
    var access: CalendarAccess { get }
    /// Called when events, calendars or access may have changed
    var onChange: () -> Void { get set }
    /// Have macOS ask the person, once. `onChange` follows.
    func ask()
    func calendars() -> [CalendarName]
    func events(from: Date, to: Date) async -> [CalendarEvent]
}

/// What's next, and how long until it starts. It only ever reads.
@MainActor @Observable
public final class CalendarPlugin: InsidePlugin {
    public static let skip = "skip"     // the setting with the calendars left out, one to a line
    public static let manifest = Manifest(
        id: "calendar", name: "Calendar", summary: "What’s next, and how long until it starts", version: "1.0", author: "Softkey", symbol: "calendar",
        pages: [.init(id: "next", name: "Calendar", refresh: 5)],
        settings: [
            .init(key: skip, label: "Calendars", kind: .lines),
            .init(key: "hide", label: "Hide Titles", kind: .toggle, initial: "false"),
            .init(key: "allDay", label: "Include All-Day Events", kind: .toggle, initial: "true"),
            .init(key: "warn", label: "Tell Me Before", kind: .choice, initial: "5 minutes", options: ["None", "2 minutes", "5 minutes", "10 minutes", "15 minutes"]),
        ],
        uses: ["Your calendars, only to read them. Nothing leaves this Mac."])

    public private(set) var access = CalendarAccess.notAsked
    public private(set) var calendars: [CalendarName] = []

    @ObservationIgnored private let source: any CalendarSource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var send: ((Reply) -> Void)?       // nil while it is off
    @ObservationIgnored private var settings: [String: String] = [:]
    @ObservationIgnored private var hours = "24"
    @ObservationIgnored private var events: [CalendarEvent]?       // nil until the first look
    @ObservationIgnored private var loaded = Date.distantPast
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private var chosen: (id: String, at: Date)?    // the event being looked at, if not the next one
    @ObservationIgnored private var ticking: Task<Void, Never>?

    public init(source: any CalendarSource, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.source = source; self.calendar = calendar; self.now = now
    }

    // MARK: Being a plugin

    public func start(settings: [String: String], send: @escaping (Reply) -> Void) {
        stop()
        self.settings = settings
        self.send = send
        source.onChange = { [weak self] in self?.look() }
        if source.access == .notAsked { source.ask() }
        look()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.tick()
            }
        }
    }

    public func stop() {
        ticking?.cancel()
        source.onChange = {}
        send = nil
        events = nil
        calendars = []
        chosen = nil
        loads += 1
    }

    public func refresh(_ page: String, hours: String) {
        self.hours = hours
        draw()
    }

    public func press(_ key: String) {
        let today = today, place = place(in: today)
        switch key {
        case "soft2", "up": if let earlier = place.earlier { chosen = (today[earlier].id, now()) }
        case "soft3", "down": if let later = place.later { chosen = (today[later].id, now()) }
        case "soft4": chosen = nil
        default: return
        }
        draw()
    }

    /// Every few seconds, whether or not the page is showing
    func tick() {
        guard send != nil else { return }
        let age = now().timeIntervalSince(loaded)
        if source.access != access || age > 300 || age < 0 || !calendar.isDate(loaded, inSameDayAs: now()) { look() }
        warn()
    }

    private func look() {
        guard send != nil else { return }
        access = source.access
        guard access == .allowed else {
            events = nil
            calendars = []
            warn()
            return draw()
        }
        calendars = source.calendars()
        loads += 1
        loaded = now()
        let mine = loads, start = calendar.startOfDay(for: now()), end = calendar.date(byAdding: .day, value: 8, to: start)!
        Task {
            let found = await source.events(from: start, to: end)
            guard mine == loads else { return }     // turned off, or a newer look is on its way
            let skipped = Set((settings[Self.skip] ?? "").split(separator: "\n").map(String.init))
            events = found.filter { !skipped.contains($0.calendar) && (!$0.isAllDay || settings["allDay"] != "false") }
                .sorted { ($0.start, $0.isAllDay ? 0 : 1, $0.id) < ($1.start, $1.isAllDay ? 0 : 1, $1.id) }
            warn()
            draw()
        }
    }

    // MARK: Which events

    private var today: [CalendarEvent] {
        let start = calendar.startOfDay(for: now()), end = calendar.date(byAdding: .day, value: 1, to: start)!
        return (events ?? []).filter { $0.start < end && ($0.end > start || $0.start >= start) }
    }

    /// The first that hasn't started. One that has only just begun still counts, for anyone running late.
    private var next: CalendarEvent? { events?.first { !$0.isAllDay && $0.start > now().addingTimeInterval(-300) } }

    /// What Earlier and Later lead to
    private func place(in today: [CalendarEvent]) -> (at: Int?, earlier: Int?, later: Int?) {
        if let chosen, now().timeIntervalSince(chosen.at) < 60, let at = today.firstIndex(where: { $0.id == chosen.id }) {
            return (at, at > 0 ? at - 1 : nil, at + 1 < today.count ? at + 1 : nil)
        }
        chosen = nil
        guard let next, let at = today.firstIndex(where: { $0.id == next.id }) else { return (nil, today.indices.last, nil) }
        return (nil, at > 0 ? at - 1 : nil, at + 1 < today.count ? at + 1 : nil)
    }

    private func warn() {
        var text: String?
        if let minutes = settings["warn"]?.split(separator: " ").first.flatMap({ Double($0) }) {
            // It goes again a minute after the start. The words stay the same, so it only lights the screen once.
            let soon = events?.first { !$0.isAllDay && $0.start.timeIntervalSince(now()) <= minutes * 60 && $0.start.timeIntervalSince(now()) > -60 }
            text = soon.map { "\(clock($0.start)) \(title($0))" }
        }
        send?(.alert(text, sound: false))
    }

    // MARK: The page

    private func draw() { send?(.page("next", page)) }

    private var page: PageContent {
        switch access {
        case .notAsked: return PageContent(title: "Calendar", big: "Waiting", lines: ["Answer the question on your Mac"])
        case .refused: return PageContent(title: "Calendar", big: "No access", lines: ["Turn on Softkey for Calendars, in", "Settings > Privacy & Security"])
        case .allowed: break
        }
        guard let events else { return PageContent(title: "Calendar", lines: ["Looking"]) }
        let today = today, place = place(in: today), keys = [place.earlier == nil ? "" : "Earlier", place.later == nil ? "" : "Later", place.at == nil ? "" : "Next"]
        if let at = place.at {
            let event = today[at]
            return PageContent(title: "Today", detail: "\(at + 1) of \(today.count)", big: title(event), lines: [when(event), progress(event)], keys: keys)
        }
        guard let next else {
            let rest = events.filter { $0.isAllDay }.prefix(3).map(line)
            return PageContent(title: "Calendar", big: "Nothing soon", lines: rest.isEmpty ? ["Nothing in the next week"] : Array(rest.prefix(2)), keys: keys)
        }
        // All-day events for today have no better place, so they come first
        let after = today.filter { $0.isAllDay } + events.filter { $0.start >= next.start && $0.id != next.id && !(today.contains($0) && $0.isAllDay) }
        return PageContent(title: title(next), detail: dayAndTime(next.start), big: countdown(to: next.start), lines: after.prefix(3).map(line), keys: keys, isAgenda: true)
    }

    private func title(_ event: CalendarEvent) -> String {
        if settings["hide"] == "true" { return "Busy" }
        let words = event.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? "No title" : words
    }

    private func line(_ event: CalendarEvent) -> String {
        let isToday = event.start < calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now()))!
        return "\(event.isAllDay ? (isToday ? "All day" : day(event.start)) : dayAndTime(event.start))  \(title(event))"
    }

    private func when(_ event: CalendarEvent) -> String {
        event.isAllDay ? "All day" : event.end > event.start ? "\(clock(event.start)) to \(clock(event.end))" : clock(event.start)
    }

    private func progress(_ event: CalendarEvent) -> String {
        if event.isAllDay { return "" }
        if event.start > now() { return "Starts \(countdown(to: event.start))" }
        return event.end > now() ? "On now" : "Finished"
    }

    func countdown(to date: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now()) / 60).rounded(.up))
        if minutes <= 0 { return "Now" }
        if minutes < 60 { return "in \(minutes) min" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now()), to: calendar.startOfDay(for: date)).day ?? 0
        if minutes >= 24 * 60 { return days == 1 ? "Tomorrow" : "in \(days) days" }
        return "in \(minutes / 60) h" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
    }

    private func dayAndTime(_ date: Date) -> String { calendar.isDate(date, inSameDayAs: now()) ? clock(date) : "\(day(date)) \(clock(date))" }
    private func day(_ date: Date) -> String { ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][calendar.component(.weekday, from: date) - 1] }
    private func clock(_ date: Date) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: date), hour = time.hour ?? 0, minute = time.minute ?? 0
        return hours == "12" ? String(format: "%d:%02d %@", (hour + 11) % 12 + 1, minute, hour < 12 ? "am" : "pm") : String(format: "%02d:%02d", hour, minute)
    }
}

#if DEBUG
/// Made-up calendars, for the tests and for pictures of the app
@MainActor public final class PretendCalendar: CalendarSource {
    public var access: CalendarAccess
    public var onChange: () -> Void = {}
    public var all: [CalendarEvent]
    public var names = [CalendarName(id: "home", name: "Home"), CalendarName(id: "work", name: "Work"), CalendarName(id: "days", name: "Holidays")]
    public private(set) var asked = 0
    public private(set) var looks = 0
    public init(access: CalendarAccess, events: [CalendarEvent] = []) { self.access = access; all = events }
    public func ask() { asked += 1 }
    public func answer(_ access: CalendarAccess) { self.access = access; onChange() }
    public func calendars() -> [CalendarName] { names }
    public func events(from: Date, to: Date) async -> [CalendarEvent] { looks += 1; return all.filter { $0.start < to && $0.end >= from } }

    /// A likely sort of day, around now
    public static func example(now: Date = Date()) -> PretendCalendar {
        func event(_ id: String, _ title: String, _ minutes: Double, _ length: Double, _ calendar: String) -> CalendarEvent {
            let start = now.addingTimeInterval(minutes * 60)
            return CalendarEvent(id: id, title: title, start: start, end: start.addingTimeInterval(length * 60), calendar: calendar)
        }
        return PretendCalendar(access: .allowed, events: [event("a", "Breakfast club", -90, 60, "work"), event("b", "Kettle tasting", 24.9, 45, "work"),
                                                          event("c", "Call the plumber", 85, 15, "home"), event("d", "Teapot committee", 130, 60, "work"), event("e", "Film night", 260, 120, "home")])
    }
}
#endif
