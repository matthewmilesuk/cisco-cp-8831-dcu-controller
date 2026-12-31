import Foundation
import Testing
@testable import DCUKit

@Suite struct ReadingsTests {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func reading(_ seconds: Double, load: Double = 0.5) -> Reading { Reading(time: start.addingTimeInterval(seconds), load: load, memory: 0.4, down: 100, up: 10) }

    @Test func thisMac() async throws {
        let meter = Meter()
        #expect(meter.read() == nil)        // nothing to compare with yet
        try await Task.sleep(for: .milliseconds(400))
        let one = try #require(meter.read())
        #expect((0...1).contains(one.load) && (0.02...1).contains(one.memory) && one.down >= 0 && one.up >= 0 && one.down.isFinite)
        #expect(meter.read(now: Date().addingTimeInterval(120)) == nil)     // after a sleep, an average would mislead
        #expect(Meter.started()! < Date() && (0.01...1).contains(Meter.disk()!))
        #expect(Meter.traffic().down > 0)
    }

    @Test func averagesOverLongerSpans() {
        var trail = Trail()
        for i in 0..<100 { trail.add(reading(Double(i), load: i % 10 < 5 ? 0 : 1)) }
        #expect((60...63).contains(trail.readings(.live).count) && trail.readings(.hour).count == 10 && trail.readings(.day).count == 1)
        #expect(trail.readings(.hour).allSatisfy { abs($0.load - 0.5) < 0.001 } && trail.began == start && trail.latest?.time == start.addingTimeInterval(99))
        for i in stride(from: 100.0, to: 200_000, by: 60) { trail.add(reading(i)) }
        #expect(trail.readings(.hour).count <= 363 && trail.readings(.day).count <= 363)
    }

    @Test func aGapIsNotJoinedUp() {
        var trail = Trail()
        for i in [0.0, 1, 2, 30, 31] { trail.add(reading(i)) }
        #expect(trail.lines(.live).map(\.count) == [3, 2])
    }

    @Test func servers() {
        var checks = Checks()
        func look(_ seconds: Double, _ state: PageContent.Tile.State, ms: Double? = 5) { checks.add([.init(text: "NAS", state: state, ms: ms), .init(text: "New", state: .plain)], at: start.addingTimeInterval(seconds)) }
        look(0, .ok); look(1, .bad)         // too soon to count twice
        look(30, .ok, ms: 1500); look(60, .bad); look(90, .ok)
        #expect(checks.names == ["NAS", "New"] && checks.checks("NAS").map(\.state) == [.good, .slow, .down, .good] && checks.checks("New").isEmpty)
        #expect(checks.checks("NAS")[2].milliseconds == nil)
        let bar = checks.bar("NAS", seconds: 200, now: start.addingTimeInterval(120))
        #expect(bar.map(\.state) == [nil, .good, .slow, .down, .good] && bar.first?.from == 0 && bar.last?.to == 1)
        #expect(zip(bar, bar.dropFirst()).allSatisfy { $0.to == $1.from })
        // Long since anyone looked, so it doesn't claim to know
        #expect(checks.bar("NAS", seconds: 1000, now: start.addingTimeInterval(900)).last?.state == nil)
        #expect(checks.bar("New", seconds: 100, now: start) == [.init(state: nil, from: 0, to: 1)])
        checks.add([.init(text: "Other", state: .ok)], at: start.addingTimeInterval(100))
        #expect(checks.checks("NAS").isEmpty)       // taken off the list
    }
}
