import Foundation
import Network
import Testing
@testable import DCUKit

/// A pretend web server on this Mac, so no test needs the internet
final class PretendServer: @unchecked Sendable {
    private let listener = try! NWListener(using: .tcp, on: .any)
    private(set) var port = 0
    private var most = 0, now = 0
    private let queue = DispatchQueue(label: "pretend")
    private let answer: ((_ request: String) -> (status: String, body: String))?
    var mostAtOnce: Int { queue.sync { most } }

    /// Without an answer of your own, it sends back what it was sent
    init(answer: ((String) -> (status: String, body: String))? = nil) async {
        self.answer = answer
        listener.newConnectionHandler = { [self] in serve($0) }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: queue)
        }
        port = Int(listener.port!.rawValue)
    }
    deinit { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private static func length(of request: String) -> Int {
        let head = request.range(of: "\r\n\r\n").map { request[..<$0.upperBound] } ?? ""
        let body = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }?.split(separator: " ").last.flatMap { Int($0) } ?? 0
        return head.utf8.count + body
    }

    private func read(_ connection: NWConnection, _ earlier: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, _, _ in
            guard let data else { return connection.cancel() }
            let all = earlier + data, request = String(decoding: all, as: UTF8.self)
            // A body can come after the rest
            guard request.contains("\r\n\r\n"), all.count >= Self.length(of: request) else { return read(connection, all) }
            let path = String(request.split(separator: " ").dropFirst().first ?? "")
            var status = "200 OK", extra = "", body = request, wait = 0.0
            if path.hasPrefix("/to?") { status = "302 Found"; extra = "Location: \(path.dropFirst(4))\r\n"; body = "" }
            if path == "/big" { body = String(repeating: "x", count: 300_000) }
            if path == "/json" { body = #"{"rooms":["Hall"]}"# }
            if path == "/slow" { wait = 0.2 }
            if let answer { (status, body) = answer(request) }
            now += 1; most = max(most, now)
            queue.asyncAfter(deadline: .now() + wait) { [self] in
                now -= 1
                connection.send(content: Data("HTTP/1.1 \(status)\r\n\(extra)X-Kind: test\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), isComplete: true, completion: .contentProcessed { _ in })
            }
        }
    }
}

@MainActor @Suite(.serialized) struct ScriptTests {
    init() {
        let build = repository.appending(path: "mac/.build/debug")
        Plugin.scriptRunner = build.appending(path: "softkey-script")
        if Plugin.storeFolder == nil { Plugin.storeFolder = FileManager.default.temporaryDirectory.appending(path: "softkey-store-\(UUID().uuidString)") }
    }

    func plugin(_ script: String, id: String = "s\(UUID().uuidString)", extra: String = #""hosts":["127.0.0.1"]"#) throws -> Plugin {
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"id":"\#(id)","name":"T","summary":"","version":"1","script":"plugin.js","pages":[{"id":"p","name":"P"}],"settings":[{"key":"address","label":"Address","kind":"text"}],\#(extra)}"#.write(to: folder.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
        try script.write(to: folder.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
        return try Plugin(folder: folder, isBuiltIn: false)
    }

    /// Runs a script that ends with done(text), and gives back the text
    func result(_ body: String, extra: String = #""hosts":["127.0.0.1"]"#, settings: [String: String] = [:]) async throws -> String {
        let plugin = try plugin("const done = text => show('p', {big: String(text)});\n(async () => { \(body) })().catch(e => done('refused: ' + e.message))", extra: extra)
        plugin.start(settings: settings)
        try await wait("an answer to \(body)") { plugin.pages["p"]?.big != nil || plugin.status != .running }
        defer { plugin.stop() }
        return plugin.pages["p"]?.big ?? "\(plugin.status) \(plugin.log)"
    }

    @Test func pagesKeysAlertsAndSettings() async throws {
        let plugin = try plugin("""
            let presses = 0
            on('refresh', (page, {hours}) => show(page, {title: settings.address, big: hours, tiles: [{text: 'A', state: 'ok'}]}))
            on('key', (key, page) => { presses++; if (key === '9') home(); else { alert(key + page, {sound: true}); log({presses}) } })
            """)
        var rang = false, went = false
        plugin.onAlert = { rang = $0 }
        plugin.onHome = { went = true }
        plugin.start(settings: ["address": "here"])
        try await wait("the page") { plugin.pages["p"] == PageContent(title: "here", big: "24", tiles: [.init(text: "A", state: .ok)]) }
        plugin.press("soft2", on: "p")
        try await wait("the alert") { plugin.alert == "soft2p" && rang && plugin.log == [#"{"presses":1}"#] }
        plugin.press("mute", on: nil)
        try await wait("a key from everywhere") { plugin.alert == "mutenull" }
        plugin.press("9", on: "p")
        try await wait("home") { went }
        plugin.stop()
        #expect(plugin.status == .off && plugin.alert == nil)
    }

    @Test func aRushOfPagesEndsOnTheLastOne() async throws {
        #expect(try await result("for (let i = 0; i <= 20000; i++) done(i)") == "20000")
    }

    @Test func nothingElseIsWithinReach() async throws {
        #expect(try await result("done([typeof require, typeof process, typeof fetch, typeof XMLHttpRequest, typeof window, typeof load, typeof readFile].join())") == Array(repeating: "undefined", count: 7).joined(separator: ","))
        for sneaky in ["eval('1')", "new Function('return 1')()", "(() => {}).constructor('return 1')()", "(async () => {}).constructor('return 1')()", "(function* () {}).constructor('return 1')()", "Reflect.construct(show.constructor, ['return 1'])", "await import('./plugin.js')", "await import('data:text/javascript,1')"] {
            #expect(try await result("\(sneaky); done('LET THROUGH')").hasPrefix("refused"), "\(sneaky)")
        }
        #expect(try await result("settings.address = 'x'; settings.more = 'y'; done(settings.address + settings.more)", settings: ["address": "a"]) == "aundefined")
    }

    @Test func aMistakeIsExplained() async throws {
        let broken = try plugin("log('hi')\nnonsense(")
        broken.start(settings: [:])
        try await wait("it to stop") { broken.status == .stopped("Its script has a mistake") && broken.log.contains { $0.contains("SyntaxError") } }
        // One in a handler is only noted, and the next key still works
        let clumsy = try plugin("on('key', async key => { if (key === '1') missing(); await null; if (key === '2') throw new Error('later'); alert(key) })")
        clumsy.start(settings: [:])
        for key in ["1", "2", "3"] { clumsy.press(key, on: "p") }
        try await wait("the third key") { clumsy.alert == "3" }
        #expect(clumsy.log.count == 2 && clumsy.log[0].contains("missing") && clumsy.log[1].contains("later") && clumsy.status == .running)
        clumsy.stop()
    }

    @Test(arguments: ["while (true) {}", "on('key', async () => { while (true) await null })", "on('key', () => { while (true) try { while (true) {} } catch {} })", "every(0.1, () => { for (;;) show('p', {}) })"])
    func runningTooLongStopsOnlyThatPlugin(_ script: String) async throws {
        let bad = try plugin(script), good = try plugin("on('key', key => alert(key))")
        bad.start(settings: [:]); good.start(settings: [:])
        bad.press("1", on: "p")
        try await wait("the limit") { bad.status == .stopped("It ran too long without a break") }
        good.press("5", on: "p")
        try await wait("the other") { good.alert == "5" }
        good.stop()
    }

    @Test(arguments: ["const a = []; while (true) a.push(new Array(1000).fill(a.length))", "const a = []; every(0.05, () => a.push(new Uint8Array(4 << 20).fill(1)))", "let s = 'x'.repeat(1 << 20); const a = []; every(0.05, () => { for (let i = 0; i < 4; i++) a.push([...s].join(i)) })"])
    func usingTooMuchMemoryStopsIt(_ script: String) async throws {
        let plugin = try plugin(script)
        plugin.start(settings: [:])
        try await wait("the limit") { plugin.status == .stopped("It used too much memory") }
    }

    /// Rubbish that can be cleared away must not count against a plugin
    @Test func aBusyPluginIsLeftAlone() async throws {
        let plugin = try plugin("const text = JSON.stringify(Array.from({length: 9000}, (_, i) => ({id: i, name: 'Room ' + i}))); let n = 0; every(0.05, () => { JSON.parse(text); show('p', {big: String(++n)}) })")
        plugin.start(settings: [:])
        try await wait("100 goes") { plugin.pages["p"]?.big == "100" || plugin.status != .running }
        #expect(plugin.status == .running, "\(plugin.log)")
        plugin.stop()
    }

    @Test func timers() async throws {
        #expect(try await result("let n = 0; const id = every(0.05, () => { if (++n === 3) { cancel(id); after(0.3, () => done(n)) } })") == "3")
        #expect(try await result("const id = after(0.05, () => done('no')); cancel(id); after(0.3, () => done('cancelled'))") == "cancelled")
        #expect(try await result("every('soon', () => {})").hasPrefix("refused"))
        #expect(try await result("for (let i = 0; i < 100; i++) every(1, () => {})").contains("Too many timers"))
    }

    @Test func theTime() async throws {
        let zone = TimeZone(identifier: "Asia/Tokyo")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = calendar.dateComponents([.year, .month, .day, .weekday], from: Date())
        #expect(try await result("const t = time('Asia/Tokyo'); done([t.weekday, t.day, t.date, typeof t.hour, t.year, time('Not/Real'), typeof time().minute])")
            == "\(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][now.weekday! - 1]),\(now.day!),\(String(format: "%d-%02d-%02d", now.year!, now.month!, now.day!)),number,\(now.year!),,number")
    }

    @Test func smallValuesAreKept() async throws {
        let script = "const n = Number(store.get('n') || 0) + 1; store.set('n', n); show('p', {big: String(n)}); on('key', () => store.set('big', 'x'.repeat(5000)))"
        let first = try plugin(script, id: "kept")
        first.start(settings: [:])
        try await wait("the first") { first.pages["p"]?.big == "1" }
        first.press("1", on: "p")
        try await wait("a refusal") { first.log == ["Error: store is only for small values"] }
        first.start(settings: [:])
        try await wait("the second") { first.pages["p"]?.big == "2" }
        first.stop()
        let other = try plugin(script, id: "other")
        other.start(settings: [:])
        try await wait("another plugin's own") { other.pages["p"]?.big == "1" }
        other.stop()
    }

    @Test func fetching() async throws {
        let server = await PretendServer(), here = "http://127.0.0.1:\(server.port)"
        #expect(try await result("const r = await http('\(here)/json'); done(r.status + r.headers['x-kind'] + r.json().rooms[0])") == "200testHall")
        let sent = try await result("done((await http('\(here)/', {method: 'post', headers: {'X-Key': 'k'}, body: 'hello'})).text)")
        #expect(sent.hasPrefix("POST / ") && sent.contains("X-Key: k") && sent.hasSuffix("hello"))
        #expect(try await result("await http('\(here)/big')") == "refused: The reply was over 256 KB")
        #expect(try await result("await http('\(here)/slow', {timeout: 0.1})") == "refused: No answer in time")
        #expect(try await result("await http('http://127.0.0.1:9/')") == "refused: Refused the connection")
        let quiet = await PretendServer(), slow = "http('http://127.0.0.1:\(quiet.port)/slow')"
        #expect(try await result("done((await Promise.all([\(slow), \(slow), \(slow), \(slow)])).length + (await Promise.all([\(slow), \(slow)])).length)") == "6")
        #expect(quiet.mostAtOnce == 4)
        #expect(try await result("for (let i = 0; i < 3; i++) \(slow); connect('127.0.0.1', 9, 1); ping('127.0.0.1', 1)").contains("too much at once"))
    }

    @Test func onlyTheListedHosts() async throws {
        let server = await PretendServer(), port = server.port
        for address in ["http://localhost:\(port)/", "http://127.1:\(port)/", "http://2130706433:\(port)/", "http://127.0.0.1@localhost:\(port)/", "http://localhost:\(port)/?127.0.0.1", "http://%6cocalhost:\(port)/", "file:///etc/hosts", "nonsense", ""] {
            #expect(try await result("await http('\(address)'); done('LET THROUGH')").hasPrefix("refused"), "\(address)")
        }
        // A server that sends it somewhere else
        #expect(try await result("await http('http://127.0.0.1:\(port)/to?http://localhost:\(port)/'); done('LET THROUGH')") == "refused: localhost is not one of this plugin's hosts")
        #expect(try await result("done((await http('http://127.0.0.1:\(port)/to?/json')).json().rooms[0])") == "Hall")
        // Allowed to go to both, but a key for one is not given to the other
        let both = #""hosts":["127.0.0.1","localhost"]"#
        let moved = try await result("done((await http('http://127.0.0.1:\(port)/to?http://localhost:\(port)/', {headers: {Authorization: 'secret', cookie: 'secret', 'X-Api-Key': 'secret', 'X-Other': 'kept'}})).text)", extra: both)
        #expect(moved.contains("Host: localhost") && !moved.contains("secret") && moved.contains("X-Other: kept"))
        let same = try await result("done((await http('http://127.0.0.1:\(port)/to?/x', {headers: {Authorization: 'mine'}})).text)")
        #expect(same.contains("Authorization: mine"))
        // The host can come from a setting, however it is written
        for value in ["127.0.0.1", "127.0.0.1:\(port)", "http://127.0.0.1:\(port)/x", " 127.0.0.1. "] {
            #expect(try await result("done((await http('http://127.0.0.1:\(port)/json')).status)", extra: #""hosts":["setting:address"]"#, settings: ["address": value]) == "200", "\(value)")
        }
        #expect(try await result("await http('http://127.0.0.1:\(port)/'); done('LET THROUGH')", extra: #""hosts":["setting:address"]"#).hasPrefix("refused"))
        #expect(try await result("await http('http://127.0.0.1:\(port)/'); done('LET THROUGH')", extra: #""uses":[]"#).hasPrefix("refused"))
    }

    @Test func lookingForServers() async throws {
        let server = await PretendServer()
        #expect(try await result("done([await connect('127.0.0.1', \(server.port), 2), await connect('127.0.0.1', 9, 2), await ping('127.0.0.1', 2)])") == "true,false,true")
        for call in ["connect('localhost', \(server.port), 1)", "ping('localhost', 1)", "ping('-c', 1)", "connect('127.0.0.1', 99999, 1)", "connect('127.0.0.1', NaN, 1)"] {
            #expect(try await result("await \(call); done('LET THROUGH')").hasPrefix("refused"), "\(call)")
        }
    }

    @Test func stoppingLetsItSayGoodbye() async throws {
        let server = await PretendServer()
        let plugin = try plugin("on('stop', async () => { store.set('ended', 'yes'); await http('http://127.0.0.1:\(server.port)/'); store.set('told', 'yes') })", id: "bye")
        plugin.start(settings: [:])
        try await Task.sleep(for: .milliseconds(300))
        plugin.stop()
        try await wait("the goodbye") { (try? String(contentsOf: Plugin.storeFile(for: "bye")!, encoding: .utf8))?.contains("told") == true }
    }

    @Test func badScriptPluginsAreRefused() throws {
        for extra in [#""hosts":["*"]"#, #""hosts":["https://a.example"]"#, #""hosts":["setting:nope"]"#, #""everywhere":["soft1"]"#, #""everywhere":{"keys":["mute"],"needs":"nope"}"#, #""run":["sh"]"#] {
            #expect(throws: (any Error).self, "\(extra)") { try plugin("", extra: extra) }
        }
        #expect(throws: (any Error).self) { try plugin(String(repeating: " ", count: 65 << 10)) }
        let folder = try plugin("").folder
        try FileManager.default.moveItem(at: folder.appending(path: "plugin.js"), to: folder.appending(path: "real.js"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "plugin.js"), withDestinationURL: folder.appending(path: "real.js"))
        #expect(throws: (any Error).self) { try Plugin(folder: folder, isBuiltIn: false) }
    }

    @Test func keysFromEverywhere() throws {
        let plain = try plugin("", extra: #""everywhere":["mute"]"#).manifest, picky = try plugin("", extra: #""everywhere":{"keys":["volumeUp","volumeDown"],"needs":"address"}"#).manifest
        #expect(plain.wants(.mute) && !plain.wants(.volumeUp) && plain.everywhere?.needs == nil)
        #expect(picky.wants(.volumeUp) && !picky.wants(.mute) && picky.everywhere?.needs == "address")
    }
}
