import Foundation
import Testing
@testable import DCUKit

@MainActor func wait(_ what: String, until done: () -> Bool) async throws {
    for _ in 0..<500 { if done() { return }; try await Task.sleep(for: .milliseconds(10)) }
    Issue.record("Gave up waiting: \(what)")
}

@MainActor @Suite struct DialPadTests {
    @Test func theUnitShowsWhatWeAskedFor() async throws {
        let pad = DialPad(), unit = SimulatedDCU()
        pad.look.screen = try pattern()
        pad.look.contrast = 22
        pad.connect(unit)
        try await wait("the screen") { unit.current.glass == pad.look.screen }
        #expect(unit.current.backlight && unit.current.contrast == 22 && unit.current.problems.isEmpty)
    }

    @Test func everythingComesBackAfterAnUnplug() async throws {
        let pad = DialPad(), first = SimulatedDCU()
        var reason: String?
        pad.onDisconnect = { reason = $0 }
        pad.connect(first)
        try await wait("the first screen") { first.current.rowsReceived == 162 }
        first.unplug()
        try await wait("the unplug") { reason != nil }
        #expect(pad.connection == nil)
        pad.look.screen = try pattern()     // drawn while nothing is plugged in
        pad.look.light = .third
        let second = SimulatedDCU()
        pad.connect(second)
        try await wait("the screen to return") { second.current.glass == pad.look.screen && second.current.light == .third }
    }

    @Test func aRushOfScreensEndsOnTheLastOne() async throws {
        let pad = DialPad(), unit = SimulatedDCU()
        pad.connect(unit)
        for i in 0..<300 {
            var screen = Bitmap()
            screen[i, i % 162] = true
            pad.look.screen = screen
            if i % 50 == 0 { try await Task.sleep(for: .milliseconds(2)) }
        }
        try await wait("the last screen") { unit.current.glass == pad.look.screen }
        #expect(unit.current.rowsReceived < 300 * 2 + 162)
    }

    @Test func keysArriveOnce() async throws {
        let pad = DialPad(), unit = SimulatedDCU()
        var pressed: [Key] = []
        pad.onPress = { pressed.append($0) }
        pad.connect(unit)
        for key in Key.allCases { unit.press(key) }
        try await wait("the keys") { pressed.count == Key.allCases.count && pad.held.isEmpty }
        #expect(pressed == Key.allCases)
    }
}

extension DialPadTests {
    @Test func pressingFromTheMacGoesThroughThePretendUnit() async throws {
        let pad = DialPad()
        var pressed: [Key] = []
        pad.onPress = { pressed.append($0) }
        pad.press(.call)                // nothing connected, still works
        #expect(pressed == [.call])
        pad.connect(SimulatedDCU())
        pad.press(.star)
        try await wait("the key") { pressed == [.call, .star] }
        #expect(pad.traffic.contains { $0.isIncoming })
    }
}

@MainActor @Suite struct PluginTests {
    func folder(_ script: String, run: String = #"["sh", "plugin.sh"]"#) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"id":"t","name":"T","summary":"","version":"1","run":\#(run),"pages":[{"id":"p","name":"P"}]}"#.write(to: folder.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
        try script.write(to: folder.appending(path: "plugin.sh"), atomically: true, encoding: .utf8)
        return folder
    }

    @Test func theExamplePlugin() async throws {
        let plugin = try Plugin(folder: repository.appending(path: "mac/Plugins/this-computer"), isBuiltIn: true)
        plugin.start(settings: ["disk": "/"])
        try await wait("both pages") { plugin.pages.count == 2 }
        #expect(plugin.pages["address"]?.big?.isEmpty == false)
        #expect(plugin.pages["load"]?.bars?.count == 3)
        #expect(plugin.log.isEmpty)
        plugin.stop()
        #expect(plugin.status == .off)
    }

    @Test func aBrokenPluginOnlyStopsItself() async throws {
        let plugin = try Plugin(folder: folder("echo nonsense; echo oops >&2; exit 3"), isBuiltIn: false)
        plugin.start(settings: [:])
        try await wait("it to stop") { plugin.status == .stopped("It stopped with error 3") && plugin.log.count == 2 }
        plugin.press("5", on: "p")      // must not crash
    }

    @Test func keysAndSettingsReachIt() async throws {
        let echo = #"while read -r m; do t=$(printf %s "$m" | tr -d '"{}[]\\'); echo "{\"type\":\"log\",\"text\":\"$t\"}"; done"#
        let plugin = try Plugin(folder: folder(echo), isBuiltIn: false)
        plugin.start(settings: ["name": "value"])
        plugin.press("soft2", on: "p")
        try await wait("the messages") { plugin.log.count == 3 }
        #expect(plugin.log[0].contains("name:value"))
        #expect(plugin.log[2].contains("key:soft2"))
        plugin.stop()
    }

    @Test func aStuckPluginDoesNotHoldUpTheApp() throws {
        let plugin = try Plugin(folder: folder("sleep 20"), isBuiltIn: false)
        plugin.start(settings: [:])
        let start = Date()
        for _ in 0..<5000 { plugin.press("one", on: "p") }
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(plugin.log == [Plugin.stuck])
        plugin.stop()
    }

    @Test func badManifestsAreRefused() throws {
        for id in ["..", ".", "a/b", ""] {
            let bad = try folder("")
            try #"{"id":"\#(id)","name":"T","summary":"","version":"1","run":["sh"],"pages":[{"id":"p","name":"P"}]}"#.write(to: bad.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
            #expect(throws: (any Error).self, "\(id)") { try Plugin(folder: bad, isBuiltIn: false) }
        }
        #expect(throws: (any Error).self) { try Plugin(folder: folder("", run: "[]"), isBuiltIn: false) }
        #expect(throws: (any Error).self) { try Plugin(folder: URL(filePath: "/nowhere"), isBuiltIn: false) }
    }
}

@Test func pagesDraw() {
    let page = PageContent(title: "Servers", detail: "2 of 3 up", tiles: [.init(text: "Plex", state: .ok), .init(text: "NAS", state: .bad), .init(text: "Hall", state: .on)])
    let bitmap = PageRenderer.draw(page, softKeys: ["Back", "Details", "", ""])
    #expect(bitmap != Bitmap())
    #expect(bitmap[200, 36] && !bitmap[72, 60])     // NAS is solid, Plex is not
    let silly = PageContent(big: String(repeating: "W", count: 500), lines: Array(repeating: "x", count: 50), bars: [.init(label: "", value: .nan)])
    _ = PageRenderer.draw(silly, softKeys: Array(repeating: "Very long label indeed", count: 9))
}

@Test func linesArriveInPieces() {
    let buffer = LineBuffer()
    #expect(buffer.add(Data("one\ntw".utf8)) == ["one"])
    #expect(buffer.add(Data("o\n\nthree\n".utf8)) == ["two", "three"])
}
