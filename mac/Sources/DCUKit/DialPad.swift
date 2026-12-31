import Foundation
import Observation

public struct Traffic: Identifiable, Sendable {
    public let id: Int
    public let time: Date
    public let isIncoming: Bool
    public let data: Data
    public var isScreenRow: Bool { data.first == 0x42 }
    public var meaning: String { Packet.describe(data) }
    /// Without the empty bytes at the end
    public var hex: String {
        let used = (data.lastIndex { $0 != 0 } ?? data.startIndex) - data.startIndex + 1
        return data.prefix(max(used, 8)).map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}

/// The dial pad, whichever one is connected.
///
/// Set what you want it to show. It sends only what has changed, skips screens
/// that were replaced before they could be sent, and puts everything back when
/// a unit is plugged in again.
@MainActor @Observable
public final class DialPad {
    public struct Look: Equatable, Sendable {
        public var screen = Bitmap()
        public var backlight = true
        public var contrast = 15
        public var light = Light.off
        public init() {}
    }

    public var look = Look() { didSet { if look != oldValue { sendChanges() } } }
    public private(set) var connection: (any Connection)?
    public private(set) var held: Set<Key> = []
    public private(set) var lastKey: String?
    public private(set) var traffic: [Traffic] = []
    public var recordsTraffic = true
    /// A key went down, with contact bounce removed
    @ObservationIgnored public var onPress: (Key) -> Void = { _ in }
    @ObservationIgnored public var onDisconnect: (String) -> Void = { _ in }

    @ObservationIgnored private var sent: Look?         // nil: the unit is showing something unknown
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var restarts = 0        // a send from before one of these says nothing about now
    @ObservationIgnored private var ready = Date.distantPast
    @ObservationIgnored private var bounce = Debouncer()
    @ObservationIgnored private var pressedAt: [UInt8: Date] = [:]
    @ObservationIgnored private var nextID = 0

    public init() {}

    public func connect(_ new: any Connection) {
        disconnect()
        connection = new
        // The unit saves up keys pressed before we connected. Ignore the first moments.
        ready = Date().addingTimeInterval(new.isSimulated ? 0 : 0.15)
        new.start { [weak self, weak new] data in
            Task { @MainActor in if let self, self.connection === new { self.receive(data) } }
        } onClose: { [weak self, weak new] reason in
            Task { @MainActor in
                guard let self, let new, self.connection === new else { return }
                self.forget()
                self.onDisconnect(reason)
            }
        }
        sendChanges()
    }

    public func disconnect() {
        connection?.close()
        forget()
    }

    private func forget() {
        connection = nil
        sent = nil
        sending = false
        held = []
        pressedAt = [:]
    }

    /// Press a key from the Mac, as if it had been pressed on the unit
    public func press(_ key: Key) {
        if let pretend = connection as? SimulatedDCU { return pretend.press(key) }
        lastKey = key.name
        onPress(key)
    }

    /// Send everything again, for when the unit may have forgotten it
    public func resend() {
        restarts += 1
        sent = nil
        sendChanges()
    }

    /// Send everything and wait for it to go, for just before the Mac sleeps or the app quits
    public func finish(within seconds: Double = 1) {
        guard let connection else { return }
        restarts += 1
        sent = nil
        let gone = DispatchSemaphore(value: 0)
        connection.send(Self.changes(from: nil, to: look)) { _ in gone.signal() }
        _ = gone.wait(timeout: .now() + seconds)
    }

    public func clearTraffic() { traffic = [] }

    nonisolated static func changes(from old: Look?, to new: Look) -> [Data] {
        var packets: [Data] = []
        if old?.backlight != new.backlight { packets.append(Packet.backlight(new.backlight)) }
        if old?.contrast != new.contrast { packets.append(Packet.contrast(new.contrast)) }
        if old?.light != new.light { packets.append(Packet.light(new.light)) }
        for y in 0..<Bitmap.height where old?.screen.row(y) != new.screen.row(y) { packets.append(Packet.row(y, of: new.screen)) }
        return packets
    }

    private func sendChanges() {
        guard let connection, !sending else { return }
        let goal = look
        let packets = Self.changes(from: sent, to: goal)
        guard !packets.isEmpty else { return }
        sending = true
        let restart = restarts
        connection.send(packets) { [weak self, weak connection] worked in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                self.sending = false
                guard worked else { return }    // onClose follows
                self.sent = self.restarts == restart ? goal : nil
                packets.forEach { self.record($0, incoming: false) }
                self.sendChanges()              // it may have changed again meanwhile
            }
        }
    }

    private func receive(_ data: Data) {
        guard Date() >= ready else { return }
        record(data, incoming: true)
        guard let event = KeyEvent(data) else { return }
        let now = Date()
        if event.isDown {
            if let key = event.key { held.insert(key) }
            guard bounce.accepts(event.code, at: now) else { return }
            pressedAt[event.code] = now
            lastKey = event.name
            if let key = event.key { onPress(key) }
        } else {
            if let key = event.key { held.remove(key) }
            if let start = pressedAt.removeValue(forKey: event.code) {
                lastKey = String(format: "%@, held %.1f s", event.name, now.timeIntervalSince(start))
            }
        }
    }

    private func record(_ data: Data, incoming: Bool) {
        guard recordsTraffic else { return }
        nextID += 1
        traffic.append(Traffic(id: nextID, time: Date(), isIncoming: incoming, data: data))
        if traffic.count > 1500 { traffic.removeFirst(500) }
    }
}

/// Drops a second press of the same key within 50 ms
struct Debouncer {
    private var last: (code: UInt8, time: Date)?
    mutating func accepts(_ code: UInt8, at time: Date) -> Bool {
        if let last, last.code == code, time.timeIntervalSince(last.time) <= 0.05 { return false }
        last = (code, time)
        return true
    }
}
