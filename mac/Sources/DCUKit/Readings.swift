import Darwin
import Foundation

/// How busy this Mac was at one moment, or on average over a short while
public struct Reading: Equatable, Sendable {
    public var time: Date
    public var load: Double, memory: Double     // 0 to 1
    public var down: Double, up: Double         // bytes a second
    public init(time: Date, load: Double, memory: Double, down: Double, up: Double) {
        self.time = time; self.load = load; self.memory = memory; self.down = down; self.up = up
    }
}

public enum Span: String, CaseIterable, Sendable {
    case live = "Live", hour = "1h", day = "1D"
    public var length: Double { switch self { case .live: 60; case .hour: 3600; case .day: 86400 } }
    /// Seconds covered by each point. Longer spans show averages.
    public var step: Double { switch self { case .live: 1; case .hour: 10; case .day: 240 } }
}

/// Readings since the app was opened. Kept in memory only.
public struct Trail: Sendable {
    private var kept: [Span: [(reading: Reading, count: Double)]] = [:]
    public private(set) var began: Date?
    public init() {}
    public var latest: Reading? { kept[.live]?.last?.reading }

    public mutating func add(_ new: Reading) {
        if began == nil { began = new.time }
        for span in Span.allCases {
            func bucket(_ time: Date) -> Double { (time.timeIntervalSinceReferenceDate / span.step).rounded(.down) }
            if let (old, n) = kept[span]?.last, bucket(old.time) == bucket(new.time) {
                func mean(_ key: KeyPath<Reading, Double>) -> Double { (old[keyPath: key] * n + new[keyPath: key]) / (n + 1) }
                kept[span]![kept[span]!.count - 1] = (Reading(time: old.time, load: mean(\.load), memory: mean(\.memory), down: mean(\.down), up: mean(\.up)), n + 1)
            } else {
                kept[span, default: []].append((new, 1))
                // A little extra, so the line reaches the left edge
                if let first = kept[span]!.firstIndex(where: { new.time.timeIntervalSince($0.reading.time) < span.length + span.step * 2 }), first > 0 { kept[span]!.removeFirst(first) }
            }
        }
    }

    public func readings(_ span: Span) -> [Reading] { (kept[span] ?? []).map(\.reading) }

    /// In pieces, broken where there was nothing to go on, such as while the Mac slept
    public func lines(_ span: Span) -> [[Reading]] {
        readings(span).reduce(into: []) { lines, reading in
            if let last = lines.last?.last, reading.time.timeIntervalSince(last.time) < span.step * 3 + 1 { lines[lines.count - 1].append(reading) } else { lines.append([reading]) }
        }
    }
}

/// One look at whether a server answered
public struct Check: Equatable, Sendable {
    public enum State: Sendable { case good, slow, down }
    public var time: Date, state: State, milliseconds: Double?
}

/// Whether each server answered, since the app was opened
public struct Checks: Sendable {
    public private(set) var names: [String] = []
    private var kept: [String: [Check]] = [:]
    public init() {}
    public func checks(_ name: String) -> [Check] { kept[name] ?? [] }

    /// From the tiles the Servers plugin sends
    public mutating func add(_ tiles: [PageContent.Tile], at time: Date) {
        names = tiles.map(\.text)
        kept = kept.filter { names.contains($0.key) }
        for tile in tiles where tile.state == .ok || tile.state == .bad {
            let ms = tile.state == .ok ? tile.ms : nil
            if let last = kept[tile.text]?.last, time.timeIntervalSince(last.time) < 4 { continue }
            kept[tile.text, default: []].append(Check(time: time, state: tile.state == .bad ? .down : (ms ?? 0) > 1000 ? .slow : .good, milliseconds: ms))
            kept[tile.text]!.removeAll { time.timeIntervalSince($0.time) > 86400 }
        }
    }

    public struct Stretch: Equatable, Sendable { public var state: Check.State?; public var from: Double, to: Double }     // nil: not known. 0 to 1 along the bar.

    /// The last while as stretches of one colour
    public func bar(_ name: String, seconds: Double, now: Date) -> [Stretch] {
        let start = now.addingTimeInterval(-seconds)
        func place(_ time: Date) -> Double { min(max(time.timeIntervalSince(start) / seconds, 0), 1) }
        var bar: [Stretch] = [], reached = 0.0
        let checks = checks(name)
        for (i, check) in checks.enumerated() {
            // Each look counts until the next, but not for long if there wasn't one
            let next = i + 1 < checks.count ? checks[i + 1].time : now, end = place(min(next, check.time.addingTimeInterval(90))), from = place(check.time)
            guard end > from || (i == checks.count - 1 && end >= from && from > 0) else { continue }
            if from > reached { bar.append(Stretch(state: nil, from: reached, to: from)) }
            if let last = bar.last, last.state == check.state, last.to == from { bar[bar.count - 1].to = end } else { bar.append(Stretch(state: check.state, from: from, to: end)) }
            reached = end
        }
        if reached < 1 { bar.append(Stretch(state: nil, from: reached, to: 1)) }
        return bar
    }
}

/// Reads how busy this Mac is. None of it needs permission.
public final class Meter {
    private var ticks: (busy: Double, all: Double)?
    private var bytes: (down: UInt64, up: UInt64, time: Date)?
    public init() {}

    /// Nil the first time, as load and traffic are measured between two looks
    public func read(now: Date = Date()) -> Reading? {
        let newTicks = Self.ticks(), traffic = Self.traffic()
        defer { ticks = newTicks; bytes = (traffic.down, traffic.up, now) }
        guard let ticks, let bytes, let newTicks, newTicks.all > ticks.all else { return nil }
        let seconds = now.timeIntervalSince(bytes.time)
        guard seconds > 0, seconds < 30 else { return nil }     // it was asleep
        // A counter that goes back means a network went away
        func rate(_ new: UInt64, _ old: UInt64) -> Double { new >= old ? Double(new - old) / seconds : 0 }
        return Reading(time: now, load: min(max((newTicks.busy - ticks.busy) / (newTicks.all - ticks.all), 0), 1), memory: Self.memory() ?? 0,
                       down: rate(traffic.down, bytes.down), up: rate(traffic.up, bytes.up))
    }

    private static func ticks() -> (busy: Double, all: Double)? {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let worked = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        guard worked == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = (Double(info.cpu_ticks.0), Double(info.cpu_ticks.1), Double(info.cpu_ticks.2), Double(info.cpu_ticks.3))
        return (user + system + nice, user + system + nice + idle)
    }

    /// Used memory, counted as Activity Monitor does
    static func memory() -> Double? {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let worked = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard worked == KERN_SUCCESS else { return nil }
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        return min(max(pages * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory), 0), 1)
    }

    /// Bytes so far over Wi-Fi and Ethernet. Tunnels and the like are left out, as they'd be counted twice.
    static func traffic() -> (down: UInt64, up: UInt64) {
        var what: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], size = 0
        guard sysctl(&what, 6, nil, &size, nil, 0) == 0, size > 0 else { return (0, 0) }
        size += 4096
        var buffer = [UInt8](repeating: 0, count: size), down: UInt64 = 0, up: UInt64 = 0
        guard sysctl(&what, 6, &buffer, &size, nil, 0) == 0 else { return (0, 0) }
        buffer.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= size {
                let head = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard head.ifm_msglen > 0 else { break }
                if Int32(head.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= size {
                    let one = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if if_indextoname(UInt32(one.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        down += one.ifm_data.ifi_ibytes
                        up += one.ifm_data.ifi_obytes
                    }
                }
                at += Int(head.ifm_msglen)
            }
        }
        return (down, up)
    }

    /// When the Mac was last started
    public static func started() -> Date? {
        var time = timeval(), size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 ? Date(timeIntervalSince1970: Double(time.tv_sec)) : nil
    }

    /// How full the disk is, 0 to 1
    public static func disk() -> Double? {
        guard let values = try? URL(filePath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let all = values.volumeTotalCapacity, let free = values.volumeAvailableCapacityForImportantUsage, all > 0 else { return nil }
        return min(max(1 - Double(free) / Double(all), 0), 1)
    }
}
