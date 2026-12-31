import Foundation
import JavaScriptCore

/// The app turns these into words. See Plugin.swift.
enum Ending: Int32 { case tooLong = 10, tooBig = 11, mistake = 12, tooMany = 13 }

/// One script in one JavaScriptCore context. Everything to do with it happens on `queue`.
final class ScriptHost: @unchecked Sendable {
    static let longestRun = 2.0             // seconds without a break
    static let mostMemory = 64 << 20        // on top of what the engine starts with
    static let longestScript = 64 << 10
    static let longestPage = 100_000

    private let queue = DispatchQueue(label: "softkey.script")
    private let context = JSContext()!
    private var call: JSValue?              // the way into the script, from the prelude
    private var mistake: String?
    private var network: Connections?
    private var store: Store?
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var shown: [String: String] = [:]   // pages waiting to go, so a rush of them costs one
    private var logged = 0

    private let lock = NSLock()
    private var busySince: UInt64?
    private var startMemory = 0

    init() {
        context.exceptionHandler = { [weak self] _, error in self?.mistake = Self.describe(error) }
        startMemory = Self.memory()
        Thread.detachNewThread { [self] in while true { watch(); usleep(20_000) } }
    }

    // MARK: Limits

    private func watch() {
        if Self.memory() - startMemory > Self.mostMemory { end(.tooBig, "It used too much memory") }
        lock.lock()
        let since = busySince
        lock.unlock()
        // This clock stops while the Mac sleeps
        if let since, Double(DispatchTime.now().uptimeNanoseconds - since) / 1e9 > Self.longestRun { end(.tooLong, "It ran for more than 2 seconds without a break") }
    }

    private static func memory() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let worked = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return worked == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    private func end(_ why: Ending, _ text: String) -> Never {
        write(["type": "log", "text": text])
        _exit(why.rawValue)
    }

    /// Everything that runs the script goes through here, including what it was waiting for
    private func enter(_ work: () -> Void) {
        lock.lock(); busySince = DispatchTime.now().uptimeNanoseconds; lock.unlock()
        work()
        lock.lock(); busySince = nil; lock.unlock()
        logged = 0
        for (page, content) in shown { writeLine(#"{"type":"page","page":\#(Self.json(page)),"content":\#(content)}"#) }
        shown = [:]
    }

    // MARK: Talking to the app

    private struct Message: Decodable {
        var type: String
        var settings: [String: String]?, script: String?, hosts: [String]?, store: String?
        var page: String?, hours: String?, key: String?, confirmed: Yes?
    }
    /// Only a real true counts
    private struct Yes: Decodable {
        let isTrue: Bool
        init(from decoder: any Decoder) throws { isTrue = (try? decoder.singleValueContainer().decode(Bool.self)) == true }
    }

    func receive(_ line: String) {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else { return }
        queue.async { [self] in
            switch message.type {
            case "start": start(message)
            case "refresh": send("refresh", [message.page ?? "", ["hours": message.hours ?? "24"]])
            case "key": send("key", [message.key ?? "", message.page ?? NSNull(), ["confirmed": message.confirmed?.isTrue == true]])
            case "stop":
                send("stop", [])
                if network?.isBusy != true { exit(0) }      // otherwise it has a second to finish
            default: break
            }
        }
    }

    private func send(_ event: String, _ values: [Any]) { enter { call?.call(withArguments: [event, values]) } }

    private func write(_ message: [String: Any]) { writeLine(Self.json(message)) }
    private func writeLine(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    private static func describe(_ error: JSValue?) -> String {
        guard let error else { return "Unknown error" }
        let text = error.toString() ?? "Unknown error"
        // Where in the plugin, unless it came from the prelude
        guard error.isObject, let line = error.forProperty("line"), line.isNumber, let file = error.forProperty("sourceURL"), file.isString,
              let name = URL(string: file.toString())?.lastPathComponent else { return text }
        return "\(name):\(line.toInt32()): \(text)"
    }

    // MARK: Starting

    private func start(_ message: Message) {
        guard call == nil, let path = message.script else { return }
        guard let data = FileManager.default.contents(atPath: path), data.count <= Self.longestScript else { end(.mistake, "The script is missing, or over 64 KB") }
        network = Connections(hosts: message.hosts ?? [], settings: message.settings ?? [:], queue: queue) { [self] in end(.tooMany, "It asked for more than \(Connections.atOnce) things at once") }
        store = Store(file: message.store.map { URL(filePath: $0) })
        enter {
            call = context.evaluateScript(prelude).call(withArguments: [natives(), message.settings ?? [:]])
            if mistake == nil { context.evaluateScript(String(decoding: data, as: UTF8.self), withSourceURL: URL(filePath: path)) }
        }
        if let mistake { end(.mistake, mistake) }
    }

    /// What the prelude is built from. A returned text is what went wrong.
    private func natives() -> JSValue {
        let natives = JSValue(newObjectIn: context)!
        func add(_ name: String, _ block: Any) { natives.setObject(block, forKeyedSubscript: name as NSString) }

        let show: @convention(block) (String, String) -> String? = { [unowned self] page, content in
            guard content.utf8.count <= Self.longestPage else { return "That page is too big" }
            guard shown.count < 32 || shown[page] != nil else { return "Too many pages" }
            shown[page] = content
            return nil
        }
        let alert: @convention(block) (String, Bool) -> Void = { [unowned self] in write(["type": "alert", "text": String($0.prefix(200)), "sound": $1]) }
        let home: @convention(block) () -> Void = { [unowned self] in write(["type": "home"]) }
        let log: @convention(block) (String) -> Void = { [unowned self] text in
            logged += 1
            if logged <= 100 { write(["type": "log", "text": String(text.prefix(2000))]) }
        }
        let describe: @convention(block) (JSValue) -> String = { Self.describe($0) }
        let timer: @convention(block) (Int, Double, Bool) -> String? = { [unowned self] id, seconds, repeats in
            guard seconds.isFinite, seconds >= 0 else { return "The time must be a number of seconds" }
            guard timers.count < 64 else { return "Too many timers" }
            let wait = min(max(seconds, 0.05), 366 * 86400)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + wait, repeating: repeats ? wait : .infinity, leeway: .milliseconds(20))
            timer.setEventHandler { [unowned self] in
                if !repeats { stopTimer(id) }
                send("timer", [id])
            }
            timers[id] = timer
            timer.resume()
            return nil
        }
        let cancel: @convention(block) (Int) -> Void = { [unowned self] in stopTimer($0) }
        let time: @convention(block) (JSValue) -> Any = { zone in
            var calendar = Calendar(identifier: .gregorian)
            if !zone.isUndefined, !zone.isNull {
                guard let chosen = TimeZone(identifier: zone.toString()) else { return NSNull() }
                calendar.timeZone = chosen
            }
            let c = calendar.dateComponents([.hour, .minute, .second, .day, .month, .year, .weekday], from: Date())
            return ["hour": c.hour!, "minute": c.minute!, "second": c.second!, "day": c.day!, "month": c.month!, "year": c.year!,
                    "date": String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!),
                    "weekday": ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][c.weekday! - 1]]
        }
        let get: @convention(block) (String) -> Any = { [unowned self] in store?[$0] as Any? ?? NSNull() }
        let set: @convention(block) (String, String) -> String? = { [unowned self] in store?.set($0, $1) }

        // A reply goes back to the script as resolve(...) or reject(text)
        func answer(_ resolve: JSValue, _ reject: JSValue) -> (Result<[Any], Refusal>) -> Void {
            { [unowned self] result in
                enter {
                    switch result {
                    case .success(let values): resolve.call(withArguments: values)
                    case .failure(let why): reject.call(withArguments: [why.text])
                    }
                }
            }
        }
        let http: @convention(block) (String, String, JSValue, JSValue) -> Void = { [unowned self] in network?.http($0, options: $1, done: answer($2, $3)) }
        let connect: @convention(block) (String, Double, Double, JSValue, JSValue) -> Void = { [unowned self] in network?.connect($0, port: $1, seconds: $2, done: answer($3, $4)) }
        let ping: @convention(block) (String, Double, JSValue, JSValue) -> Void = { [unowned self] in network?.ping($0, seconds: $1, done: answer($2, $3)) }

        for (name, block) in [("show", show), ("alert", alert), ("home", home), ("log", log), ("describe", describe), ("timer", timer), ("cancel", cancel),
                              ("time", time), ("get", get), ("set", set), ("http", http), ("connect", connect), ("ping", ping)] as [(String, Any)] { add(name, block) }
        return natives
    }

    private func stopTimer(_ id: Int) { timers.removeValue(forKey: id)?.cancel() }
}

/// Small values kept across restarts, in one file for each plugin
final class Store {
    private let file: URL?
    private var values: [String: String] = [:]

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file) { values = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:] }
    }

    subscript(key: String) -> String? { values[key] }

    /// Returns what went wrong, if anything
    func set(_ key: String, _ value: String) -> String? {
        guard values[key] != value else { return nil }
        guard !key.isEmpty, key.utf8.count <= 64, value.utf16.count <= 4000 else { return "store is only for small values" }
        guard values[key] != nil || values.count < 32 else { return "store is full" }
        values[key] = value
        guard let file else { return nil }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(values).write(to: file, options: .atomic)
            return nil
        } catch { return "It could not be saved: \(error.localizedDescription)" }
    }
}

/// What a script sees. The rest of JavaScript is there, but no files, programs or web page.
private let prelude = #"""
(function (native, given) {
  'use strict'
  // Not on every kind of computer, or a way to make code from text. A plugin is one file.
  for (const make of [() => {}, async () => {}, function* () {}, async function* () {}]) Object.defineProperty(Object.getPrototypeOf(make), 'constructor', { value: undefined })
  for (const name of ['eval', 'Function', 'ShadowRealm', 'Atomics', 'FinalizationRegistry', 'Intl', 'SharedArrayBuffer', 'WeakRef', 'WebAssembly', 'console']) delete globalThis[name]
  const handlers = {}, timers = new Map()
  let lastID = 0
  const must = problem => { if (typeof problem === 'string') throw new Error(problem) }
  const report = error => native.log(native.describe(error))
  const run = (fn, values) => { try { Promise.resolve(fn(...values)).catch(report) } catch (error) { report(error) } }
  const wait = start => new Promise((resolve, reject) => start(resolve, text => reject(new Error(text))))
  const timer = (seconds, fn, repeats) => {
    if (typeof fn !== 'function') throw new TypeError('every and after need a number of seconds, then a function')
    must(native.timer(++lastID, Number(seconds), repeats))
    timers.set(lastID, { fn, repeats })
    return lastID
  }
  const globals = {
    settings: Object.freeze(Object.assign({}, given)),
    show: (page, content) => must(native.show(String(page), JSON.stringify(content === undefined ? {} : content))),
    alert: (text, options) => native.alert(text === undefined || text === null ? '' : String(text), !!(options && options.sound)),
    home: () => native.home(),
    log: text => native.log(typeof text === 'object' ? JSON.stringify(text) : String(text)),
    on: (event, fn) => {
      if (typeof fn !== 'function') throw new TypeError('on needs refresh, key or stop, then a function')
      handlers[event] = fn
    },
    http: (url, { method, headers, body, timeout } = {}) => wait((resolve, reject) => native.http(String(url), JSON.stringify({
      method: method === undefined ? 'GET' : String(method),
      headers: Object.fromEntries(Object.entries(headers || {}).map(([name, value]) => [name, String(value)])),
      body: body === undefined || body === null ? null : String(body),
      timeout: Number(timeout) || 10
    }), (status, headers, text) => resolve({ status, headers, text, json: () => JSON.parse(text) }), reject)),
    connect: (host, port, seconds) => wait((resolve, reject) => native.connect(String(host), Number(port), Number(seconds) || 5, resolve, reject)),
    ping: (host, seconds) => wait((resolve, reject) => native.ping(String(host), Number(seconds) || 5, resolve, reject)),
    every: (seconds, fn) => timer(seconds, fn, true),
    after: (seconds, fn) => timer(seconds, fn, false),
    cancel: id => { if (timers.delete(id)) native.cancel(id) },
    time: zone => native.time(zone),
    store: Object.freeze({ get: key => native.get(String(key)), set: (key, value) => must(native.set(String(key), String(value))) })
  }
  for (const name in globals) Object.defineProperty(globalThis, name, { value: globals[name], writable: true, configurable: true })
  return (event, values) => {
    if (event !== 'timer') return handlers[event] && run(handlers[event], values)
    const timer = timers.get(values[0])
    if (!timer) return
    if (!timer.repeats) timers.delete(values[0])
    run(timer.fn, [])
  }
})
"""#
