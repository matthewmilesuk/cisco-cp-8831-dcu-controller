import DCUKit
import Foundation
import Observation
import SystemConfiguration

/// Real readings from this Mac and the servers it watches, from when the app was opened
@MainActor @Observable
final class Readings {
    struct Facts { var name = "", address: String?, started: Date?, disk: Double? }

    private(set) var trail = Trail()
    private(set) var checks = Checks()
    private(set) var facts = Facts()
    @ObservationIgnored private let meter = Meter()
    @ObservationIgnored private var factsAt = Date.distantPast
    @ObservationIgnored private var isPretend = false

    /// Once a second
    func tick(now: Date = Date()) {
        guard !isPretend else { return }
        if let reading = meter.read(now: now) { trail.add(reading) }
        if abs(now.timeIntervalSince(factsAt)) > 10 {
            factsAt = now
            facts = Facts(name: SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "This Mac", address: Self.address(), started: Meter.started(), disk: Meter.disk())
        }
    }

    func add(servers tiles: [PageContent.Tile]) { if !isPretend { checks.add(tiles, at: Date()) } }

    /// This Mac's own address on whichever network it's using
    private static func address() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "Softkey" as CFString, nil, nil),
              let main = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any], let service = main["PrimaryService"] as? String,
              let own = SCDynamicStoreCopyValue(store, "State:/Network/Service/\(service)/IPv4" as CFString) as? [String: Any] else { return nil }
        return (own["Addresses"] as? [String])?.first
    }

    #if DEBUG
    /// Made up, for pictures of the app, which go on the web. Never used otherwise.
    func pretend() {
        isPretend = true
        func noise(_ seed: Double, _ t: Double) -> Double {
            func at(_ k: Double) -> Double { let x = sin(k * 127.1 + seed * 311.7) * 43758.5453; return x - x.rounded(.down) }
            let k = t.rounded(.down), f = t - k, u = f * f * (3 - 2 * f)
            return at(k) * (1 - u) + at(k + 1) * u
        }
        let now = Date()
        trail = Trail()
        func reading(_ ago: Double) -> Reading {
            let t = -ago, busy = max(0, noise(1, t * 0.09) - 0.5) * 1.5
            return Reading(time: now.addingTimeInterval(-ago), load: min(0.08 + 0.2 * noise(2, t * 0.4) + 0.6 * busy, 1), memory: 0.52 + 0.06 * noise(3, t * 0.05) + 0.05 * busy,
                           down: 2e5 + 3.5e6 * pow(noise(4, t * 0.2), 3), up: 1e5 + 9e5 * pow(noise(5, t * 0.3), 3))
        }
        for ago in stride(from: 86000.0, to: 3700, by: -60) { trail.add(reading(ago)) }
        for ago in stride(from: 3700.0, through: 0, by: -1) { trail.add(reading(ago)) }
        facts = Facts(name: "My Mac", address: "192.0.2.10", started: now.addingTimeInterval(-1_052_000), disk: 0.61)
        checks = Checks()
        for ago in stride(from: 3600.0, through: 0, by: -30) {
            checks.add([.init(text: "Router", state: .ok, ms: 2 + 2 * noise(6, ago)), .init(text: "NAS", state: .ok, ms: ago > 1500 && ago < 1680 ? 1400 : 9 + 5 * noise(7, ago)),
                        .init(text: "Plex", state: ago > 700 && ago < 860 ? .bad : .ok, ms: 40 + 30 * noise(8, ago)), .init(text: "Printer", state: .ok)], at: now.addingTimeInterval(-ago))
        }
    }
    func pretendNothing() { isPretend = true; trail = Trail(); facts = Facts(name: "My Mac"); checks = Checks() }
    #endif
}

enum Say {
    /// "236 KB/s"
    static func rate(_ bytes: Double) -> String {
        switch bytes {
        case ..<1000: "\(Int(bytes)) B/s"
        case ..<1e6: "\(Int((bytes / 1000).rounded())) KB/s"
        default: String(format: "%.1f MB/s", bytes / 1e6)
        }
    }
    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    /// "12 days", "4 hours" or "18 minutes"
    static func since(_ date: Date, now: Date = Date()) -> String {
        let minutes = max(Int(now.timeIntervalSince(date) / 60), 0), hours = minutes / 60, days = hours / 24
        func words(_ count: Int, _ one: String) -> String { "\(count) \(one)\(count == 1 ? "" : "s")" }
        return days > 0 ? words(days, "day") : hours > 0 ? words(hours, "hour") : words(minutes, "minute")
    }
    static func milliseconds(_ ms: Double) -> String { ms < 1 ? "under 1 ms" : ms < 1000 ? "\(Int(ms.rounded())) ms" : String(format: "%.1f s", ms / 1000) }
}
