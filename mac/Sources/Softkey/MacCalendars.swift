import AppKit
import DCUKit
@preconcurrency import EventKit

/// The Mac's own calendars. All the thinking is in CalendarPlugin, which is tested with made-up ones.
@MainActor final class MacCalendars: CalendarSource {
    var onChange: () -> Void = {}
    private var store: EKEventStore?        // not opened until it's needed
    private var watching: (any NSObjectProtocol)?
    private var isAsking = false
    private let queue = DispatchQueue(label: "softkey.calendars")

    static let settings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars")!

    var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        default: .refused       // including being allowed only to add events, which is no use here
        }
    }

    func ask() {
        guard !isAsking else { return }
        isAsking = true
        Task {
            _ = try? await EKEventStore().requestFullAccessToEvents()
            isAsking = false
            onChange()
        }
    }

    /// One opened before access was given may stay empty, so this is only called afterwards
    private func open() -> EKEventStore {
        if let store { return store }
        let new = EKEventStore()
        store = new
        watching = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: new, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange() }
        }
        return new
    }

    func calendars() -> [CalendarName] {
        guard access == .allowed else { return [] }
        return open().calendars(for: .event).map { CalendarName(id: $0.calendarIdentifier, name: $0.title) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func events(from: Date, to: Date) async -> [CalendarEvent] {
        guard access == .allowed else { return [] }
        nonisolated(unsafe) let store = open()      // looking things up from another thread is what Apple suggests
        return await withCheckedContinuation { done in
            queue.async {       // a big calendar can take a moment
                let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
                done.resume(returning: found.filter { event in
                    event.status != .canceled && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
                }.map { event in
                    // Every repeat of an event has the same identifier
                    CalendarEvent(id: "\(event.calendarItemIdentifier) \(event.startDate.timeIntervalSince1970)", title: event.title ?? "", start: event.startDate, end: event.endDate,
                                  isAllDay: event.isAllDay, calendar: event.calendar?.calendarIdentifier ?? "")
                })
            }
        }
    }
}
