import Foundation

/// "Are you sure?" for one key press. The plugin only gets the key once the code has been typed.
/// The rules are under "Asking first" in plugins/README.md, and are the same on every kind of computer.
@MainActor public struct Question {
    static let time = Duration.seconds(15), notDone = Duration.seconds(3)
    public enum State: Equatable { case asking, notDone(String), over }

    public let plugin: Plugin
    public let page: String, key: String, text: String, code: String
    public private(set) var typed = ""
    public private(set) var state = State.asking
    private let run: Int
    private var ends: ContinuousClock.Instant

    /// Nil if this key can just be sent
    public init?(plugin: Plugin, page: String, key: String, now: ContinuousClock.Instant = .now) {
        guard let text = plugin.pages[page]?.confirm?.question(for: key) else { return nil }
        self.plugin = plugin; self.page = page; self.key = key; self.text = text
        // Two different digits, so one key bouncing or leaned on can't be the answer
        code = (0...9).shuffled().prefix(2).map(String.init).joined()
        run = plugin.run
        ends = now + Self.time
    }

    /// Give up if time is up, or if the key now means something else
    public mutating func check(now: ContinuousClock.Instant = .now) {
        guard plugin.run == run, plugin.status == .running else { return state = .over }
        switch state {
        case .asking:
            if now >= ends { giveUp("Time ran out", now) }
            else if plugin.pages[page]?.confirm?.question(for: key) != text { giveUp("The page changed", now) }
        case .notDone: if now >= ends { state = .over }
        case .over: break
        }
    }

    /// A key while this is up. The plugin gets none of them, only the first key again if the code is right.
    public mutating func answer(_ pressed: Key, now: ContinuousClock.Instant = .now) {
        check(now: now)
        if pressed == .soft1 { return state = .over }
        guard state == .asking, let digit = pressed.digit else { return }
        typed += String(digit)
        guard typed.count == code.count else { return }
        guard typed == code else { return giveUp("That was not the code", now) }
        state = .over
        plugin.press(key, on: page, confirmed: true)
    }

    private mutating func giveUp(_ why: String, _ now: ContinuousClock.Instant) {
        state = .notDone(why)
        ends = now + Self.notDone
    }

    public func picture(now: ContinuousClock.Instant = .now) -> Bitmap {
        if case .notDone(let why) = state { return PageRenderer.draw(PageContent(title: text, big: "Not done", lines: [why]), softKeys: ["Back"]) }
        let left = max(Int(((ends - now) / .seconds(1)).rounded(.up)), 0)
        return PageRenderer.draw(PageContent(title: text, detail: "\(left) s", big: code, lines: [typed.isEmpty ? "To go ahead, type this on the number keys" : "You typed \(typed)"]), softKeys: ["Cancel"])
    }
}
