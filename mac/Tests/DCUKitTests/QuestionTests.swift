import Foundation
import Testing
@testable import DCUKit

@MainActor @Suite struct QuestionTests {
    /// Notes every key it is given. Pressing 1 changes the question, 2 leaves it the same but sends the page again.
    func plugin(confirm: String = "{soft2: 'Restart  nginx?', '5': '', call: 7}") async throws -> Plugin {
        _ = ScriptTests()       // says where the script runner is
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"id":"q","name":"Q","summary":"","version":"1","script":"plugin.js","pages":[{"id":"p","name":"P"}]}"#.write(to: folder.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
        try """
            let n = 0
            const draw = confirm => show('p', {big: String(++n), confirm})
            draw(\(confirm))
            on('key', (key, page, {confirmed}) => { log(key + confirmed); if (key === '1') draw({soft2: 'Delete everything?'}); if (key === '2') draw(\(confirm)) })
            """.write(to: folder.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
        let plugin = try Plugin(folder: folder, isBuiltIn: false)
        plugin.start(settings: [:])
        try await wait("the page") { plugin.pages["p"] != nil }
        return plugin
    }
    func type(_ code: String, in question: inout Question, now: ContinuousClock.Instant = .now) { for digit in code { question.answer(Key(rawValue: String(digit))!, now: now) } }

    @Test func theRightCode() async throws {
        let plugin = try await plugin()
        #expect(Question(plugin: plugin, page: "p", key: "3") == nil)       // not in the list, so just sent
        var question = try #require(Question(plugin: plugin, page: "p", key: "soft2"))
        #expect(question.text == "Restart nginx?" && question.code.count == 2 && question.code.first != question.code.last)
        for key in [Key.soft2, .soft3, .soft4, .up, .down, .star, .hash, .call] { question.answer(key) }    // none of these count
        #expect(question.state == .asking && question.typed.isEmpty)
        type(question.code, in: &question)
        #expect(question.state == .over)
        type(question.code, in: &question)      // only once
        plugin.press("3", on: "p")
        try await wait("the keys") { plugin.log.count == 2 }
        #expect(plugin.log == ["soft2true", "3false"])
        plugin.stop()
    }

    @Test func anythingElseSendsNothing() async throws {
        let plugin = try await plugin(), start = ContinuousClock.now
        func ask() throws -> Question { try #require(Question(plugin: plugin, page: "p", key: "soft2", now: start)) }

        var wrong = try ask()
        let first = String(wrong.code.first!)
        type(first, in: &wrong, now: start)
        #expect(wrong.state == .asking)
        type(first, in: &wrong, now: start)
        #expect(wrong.state == .notDone("That was not the code"))
        type(wrong.code, in: &wrong, now: start + .seconds(2))      // a late digit is ignored
        #expect(wrong.state == .notDone("That was not the code"))
        wrong.check(now: start + .seconds(3))
        #expect(wrong.state == .over)

        var late = try ask()
        late.check(now: start + .seconds(14.9))
        type(String(late.code.first!), in: &late, now: start + .seconds(14.9))      // doesn't add more time
        type(String(late.code.last!), in: &late, now: start + .seconds(15))
        #expect(late.state == .notDone("Time ran out"))

        var cancelled = try ask()
        cancelled.answer(.soft1, now: start)
        type(cancelled.code, in: &cancelled, now: start)
        #expect(cancelled.state == .over)
        plugin.press("3", on: "p")
        try await wait("only the last key") { plugin.log == ["3false"] }
        plugin.stop()
    }

    @Test func aChangedPage() async throws {
        let plugin = try await plugin()
        var question = try #require(Question(plugin: plugin, page: "p", key: "soft2"))
        plugin.press("2", on: "p")
        try await wait("the same question on a new page") { plugin.pages["p"]?.big == "2" }
        question.check()
        #expect(question.state == .asking)
        plugin.press("1", on: "p")
        try await wait("another question") { plugin.pages["p"]?.big == "3" }
        type(question.code, in: &question)
        #expect(question.state == .notDone("The page changed") && !plugin.log.contains("soft2true"))

        var other = try #require(Question(plugin: plugin, page: "p", key: "soft2"))
        plugin.start(settings: [:])         // restarted while it was asking
        try await wait("the page") { plugin.pages["p"] != nil }
        type(other.code, in: &other)
        #expect(other.state == .over)
        plugin.stop()
    }

    @Test func oddQuestions() async throws {
        let plugin = try await plugin()
        #expect(Question(plugin: plugin, page: "p", key: "5")?.text == "Are you sure?")
        #expect(Question(plugin: plugin, page: "p", key: "call")?.text == "Are you sure?")
        plugin.stop()
        for confirm in ["['soft2']", "true", "'yes'", "4"] {        // it makes no sense, so ask about every key
            let odd = try await self.plugin(confirm: confirm)
            #expect(Question(plugin: odd, page: "p", key: "9")?.text == "Are you sure?", "\(confirm)")
            odd.stop()
        }
        let none = try await self.plugin(confirm: "null")
        #expect(Question(plugin: none, page: "p", key: "9") == nil)
        none.stop()
    }
}
