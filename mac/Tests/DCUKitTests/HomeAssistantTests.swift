import Foundation
import Testing
@testable import DCUKit

/// Answers as Home Assistant does, for the parts the plugin uses. tests/test_home_assistant.py goes further, on Linux.
final class PretendHome: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String: (state: String, attributes: [String: Any])] = [
        "light.lamp": ("off", [:]), "scene.film": ("2026-01-01T10:00:00+00:00", [:]), "sensor.lounge": ("21.456", ["unit_of_measurement": "°C"]),
        "lock.door": ("unlocked", [:]), "media_player.kitchen": ("playing", ["volume_level": 0.4, "is_volume_muted": false])]
    private var made: [String] = [], refused = 0
    private(set) var address = ""
    private var server: PretendServer?
    var calls: [String] { lock.withLock { made } }
    var refusals: Int { lock.withLock { refused } }

    static func open() async -> PretendHome {
        let home = PretendHome()
        home.server = await PretendServer { [unowned home] in home.answer($0) }
        home.address = "http://127.0.0.1:\(home.server!.port)"
        return home
    }

    private func answer(_ request: String) -> (String, String) {
        lock.withLock {
            guard request.contains("Authorization: Bearer pretend-token\r\n") else { refused += 1; return ("401 Unauthorized", "{}") }
            let path = request.split(separator: " ")[1].split(separator: "/").map(String.init)
            if path[1] == "states" { return states[path[2]] == nil ? ("404 Not Found", "{}") : ("200 OK", text(described(path[2]))) }
            let body = request.components(separatedBy: "\r\n\r\n").last ?? ""
            guard let sent = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any], let id = sent["entity_id"] as? String else { return ("400 Bad Request", "{}") }
            made.append("\(path[2]).\(path[3]) \(id)")
            if path[3] == "toggle" {
                let isOn = states[id]?.state == "on"
                states[id]?.state = isOn ? "off" : "on"
            }
            for (key, value) in sent where key != "entity_id" { states[id]?.attributes[key] = value }
            return ("200 OK", text([described(id)]))
        }
    }
    private func described(_ id: String) -> [String: Any] {
        ["entity_id": id, "state": states[id]!.state, "attributes": states[id]!.attributes, "last_changed": Date().addingTimeInterval(-305).ISO8601Format()]
    }
    private func text(_ value: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self) }
}

@MainActor @Suite struct HomeAssistantTests {
    func start(_ home: PretendHome, token: String = "pretend-token", player: String = "") throws -> Plugin {
        _ = ScriptTests()       // says where the script runner is
        let plugin = try Plugin(folder: repository.appending(path: "plugins/optional/home-assistant"), isBuiltIn: false)
        plugin.start(settings: ["address": home.address, "token": token, "player": player, "keys": "No",
                                "items": "Lamp = light.lamp\nFilm = scene.film\nLounge = sensor.lounge\nDoor = lock.door\nGone = light.gone"])
        return plugin
    }

    @Test func tilesAndKeys() async throws {
        let home = await PretendHome.open(), plugin = try start(home)
        func tiles() -> [PageContent.Tile]? { plugin.pages["house"]?.tiles }
        try await wait("the tiles") { tiles()?.last?.state == .bad }
        #expect(tiles() == [.init(text: "Lamp", state: .plain), .init(text: "Film", state: .plain), .init(text: "21.5° Lounge", state: .plain), .init(text: "Door", state: .on), .init(text: "Gone", state: .bad)])
        plugin.press("1", on: "house")
        try await wait("the lamp") { tiles()?.first?.state == .on }
        plugin.press("2", on: "house")
        try await wait("the scene") { plugin.pages["house"]?.detail == "Film: done" }
        plugin.press("4", on: "house")
        try await wait("the door") { plugin.pages["house"]?.big == "Unlocked" }
        #expect(plugin.pages["house"]?.lines == ["Changed 5 minutes ago"])
        #expect(home.calls == ["light.toggle light.lamp", "scene.turn_on scene.film"] && plugin.log.isEmpty && plugin.status == .running)
        plugin.stop()
    }

    @Test func theVolumeKeys() async throws {
        let home = await PretendHome.open(), plugin = try start(home, player: "media_player.kitchen")
        #expect(plugin.manifest.wants(.mute) && plugin.manifest.everywhere?.needs == "player")
        plugin.press("volumeUp", on: nil)
        try await wait("the level") { plugin.alert == "Volume 45%" }
        plugin.press("mute", on: nil)
        try await wait("mute") { plugin.alert == "Muted" }
        try await wait("it to go") { plugin.alert == nil }
        #expect(home.calls == ["media_player.volume_set media_player.kitchen", "media_player.volume_mute media_player.kitchen"])
        plugin.stop()
    }

    @Test func aWrongTokenIsTriedOnce() async throws {
        let home = await PretendHome.open(), plugin = try start(home, token: "wrong")
        try await wait("it to say so") { plugin.pages["house"]?.big == "Wrong token" }
        for _ in 0..<3 { plugin.refresh("house"); plugin.press("1", on: "house") }
        try await Task.sleep(for: .milliseconds(300))
        #expect(home.refusals == 1 && plugin.status == .running)
        plugin.stop()
    }
}
