import Foundation
import Observation

/// plugin.json
public struct Manifest: Codable, Equatable, Sendable {
    public struct Page: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var refresh: Double?     // seconds between updates while it is on screen
    }
    public struct Setting: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case text, lines, secret, toggle, choice }
        public var key: String
        public var label: String
        public var kind: Kind
        public var initial: String?
        public var options: [String]?
        public var hint: String?
    }
    public var id: String
    public var name: String
    public var summary: String
    public var version: String
    public var author: String?
    public var symbol: String?          // an SF Symbols name
    public var run: [String]?           // the command, run from the plugin's own folder
    public var script: String?          // or JavaScript, which Softkey runs itself
    public var hosts: [String]?         // for a script: the only places it may connect to
    public var everywhere: Everywhere?  // for a script: keys it wants from any page

    /// A list of keys, or `{"keys": […], "needs": "player"}` to want them only once that setting is filled in
    public struct Everywhere: Codable, Equatable, Sendable {
        public var keys: [String]
        public var needs: String?
        private enum CodingKeys: CodingKey { case keys, needs }
        public init(from decoder: any Decoder) throws {
            if let list = try? decoder.singleValueContainer().decode([String].self) { keys = list; return }
            let parts = try decoder.container(keyedBy: CodingKeys.self)
            keys = try parts.decode([String].self, forKey: .keys)
            needs = try parts.decodeIfPresent(String.self, forKey: .needs)
        }
    }
    public var pages: [Page]
    public var settings: [Setting]?
    public var uses: [String]?          // in plain words, what it needs access to

    public static func load(from folder: URL) throws -> Manifest {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appending(path: "plugin.json")))
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        // It becomes a folder name, so it must not be able to point anywhere else
        guard let first = manifest.id.unicodeScalars.first, CharacterSet.alphanumerics.contains(first), manifest.id.unicodeScalars.allSatisfy(safe.contains) else {
            throw PlainError("The plugin's id must start with a letter or number, and only have letters, numbers, dots and dashes.")
        }
        guard (manifest.run?.isEmpty == false) != (manifest.script != nil), !manifest.pages.isEmpty else { throw PlainError("The plugin needs a command to run or a script, not both, and at least one page.") }
        if let script = manifest.script { try manifest.check(script, in: folder) }
        return manifest
    }

    /// Whether it asks for this key from any page, not only its own
    public func wants(_ key: Key) -> Bool { script != nil && everywhere?.keys.contains(key.rawValue) == true }

    /// The hosts it may connect to, in words. Nil for a program, which can't be held to a list.
    public var places: [String]? {
        guard script != nil else { return nil }
        return (hosts ?? []).map { host in
            guard let setting = settings?.first(where: { "setting:\($0.key)" == host }) else { return host }
            let first = setting.initial.flatMap { $0.isEmpty ? nil : ", which starts as \($0)" } ?? ""
            return "Whatever is in “\(setting.label)”\(first)"
        }
    }

    private func check(_ script: String, in folder: URL) throws {
        // Not through a link, so what you read is what runs
        guard !script.contains("/"), let file = try? FileManager.default.attributesOfItem(atPath: folder.appending(path: script).path),
              file[.type] as? FileAttributeType == .typeRegular else { throw PlainError("The script “\(script)” is not in the plugin's folder.") }
        guard (file[.size] as? Int ?? .max) <= 64 << 10 else { throw PlainError("The script is over 64 KB.") }
        for host in hosts ?? [] {
            let fine = host.hasPrefix("setting:") ? settings?.contains { "setting:\($0.key)" == host } == true : host.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._-]*/#) != nil
            guard fine else { throw PlainError("“\(host)” is not a host. Use a plain name such as api.example.com, or setting: and the key of a setting.") }
        }
        guard Set(everywhere?.keys ?? []).isSubset(of: ["volumeUp", "volumeDown", "mute"]) else { throw PlainError("Only volumeUp, volumeDown and mute can be used from any page.") }
        if let needs = everywhere?.needs, settings?.contains(where: { $0.key == needs }) != true { throw PlainError("The keys for every page need “\(needs)”, but there is no such setting.") }
    }
}

/// A plugin that is part of the app, for what macOS only lets the app itself do
@MainActor public protocol InsidePlugin: AnyObject {
    func start(settings: [String: String], send: @escaping (Reply) -> Void)
    func refresh(_ page: String, hours: String)
    func press(_ key: String)
    func stop()
}
public enum Reply { case page(String, PageContent), alert(String?, sound: Bool) }

/// One plugin, running as its own program. It reads and writes lines of JSON. See plugins/README.md.
/// A script runs inside `softkey-script`, which does the same on its behalf.
@MainActor @Observable
public final class Plugin: Identifiable {
    public enum Status: Equatable { case off, running, stopped(String) }

    /// The program that runs scripts. It sits next to the app's own.
    public static var scriptRunner = Bundle.main.bundleURL.appending(path: "Contents/Helpers/softkey-script")
    /// Where scripts keep their small values
    public static var storeFolder: URL?
    public static func storeFile(for id: String) -> URL? { storeFolder?.appending(path: "\(id).json") }

    public let manifest: Manifest
    public let folder: URL
    public let isBuiltIn: Bool
    /// If it is part of the app, rather than a program
    public let inside: (any InsidePlugin)?
    public nonisolated var id: String { manifest.id }
    public private(set) var status = Status.off
    public private(set) var pages: [String: PageContent] = [:]
    public private(set) var log: [String] = []
    /// Something the person should know, wherever they are
    public private(set) var alert: String?

    @ObservationIgnored public var onUpdate: (_ page: String) -> Void = { _ in }
    @ObservationIgnored public var onAlert: (_ sound: Bool) -> Void = { _ in }
    @ObservationIgnored public var onHome: () -> Void = {}
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var generation = 0
    /// Changes each time it is started or stopped
    public var run: Int { generation }

    public init(folder: URL, isBuiltIn: Bool) throws {
        self.folder = folder
        self.isBuiltIn = isBuiltIn
        inside = nil
        manifest = try Manifest.load(from: folder)
    }

    public init(_ manifest: Manifest, inside: any InsidePlugin) {
        folder = Bundle.main.bundleURL
        isBuiltIn = false
        self.inside = inside
        self.manifest = manifest
    }

    public func start(settings: [String: String]) {
        stop()
        generation += 1
        let mine = generation
        if let inside {
            status = .running
            return inside.start(settings: settings) { [weak self] reply in
                guard let self, generation == mine else { return }
                switch reply {
                case .page(let page, let content):
                    pages[page] = content
                    onUpdate(page)
                case .alert(let text, let sound): change(alert: text, sound: sound)
                }
            }
        }
        let process = Process(), toPlugin = Pipe(), fromPlugin = Pipe(), errors = Pipe()
        var opening: [String: Any] = ["type": "start", "settings": settings]
        if let script = manifest.script {
            process.executableURL = Self.scriptRunner
            opening["script"] = folder.appending(path: script).path
            opening["hosts"] = manifest.hosts ?? []
            opening["store"] = Self.storeFile(for: id)?.path
        } else if let run = manifest.run {
            // Through env, so "python3" is found on the path. A file in the folder comes first.
            let own = folder.appending(path: run[0])
            if FileManager.default.isExecutableFile(atPath: own.path) {
                process.executableURL = own
                process.arguments = Array(run.dropFirst())
            } else {
                process.executableURL = URL(filePath: "/usr/bin/env")
                process.arguments = run
            }
        }
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_GB.UTF-8"]
        process.standardInput = toPlugin
        process.standardOutput = fromPlugin
        process.standardError = errors

        read(fromPlugin.fileHandleForReading) { [weak self] line in if self?.generation == mine { self?.receive(line) } }
        read(errors.fileHandleForReading) { [weak self] line in if self?.generation == mine { self?.note(line) } }
        process.terminationHandler = { [weak self] ended in
            let code = ended.terminationStatus, crashed = ended.terminationReason == .uncaughtSignal
            Task { @MainActor in
                guard let self, self.generation == mine else { return }
                self.process = nil
                self.input = nil
                self.alert = nil
                self.status = .stopped(self.reason(code, crashed: crashed))
            }
        }
        do {
            try process.run()
            let writing = toPlugin.fileHandleForWriting.fileDescriptor
            _ = fcntl(writing, F_SETNOSIGPIPE, 1)
            _ = fcntl(writing, F_SETFL, fcntl(writing, F_GETFL) | O_NONBLOCK)   // a stuck plugin must not stop the app
            self.process = process
            input = toPlugin.fileHandleForWriting
            status = .running
            send(opening)
            manifest.pages.forEach { refresh($0.id) }
        } catch { status = .stopped(error.localizedDescription) }
    }

    private func reason(_ code: Int32, crashed: Bool) -> String {
        if manifest.script != nil {
            if crashed { return "It crashed" }
            switch code {       // as in ScriptHost.swift
            case 10: return "It ran too long without a break"
            case 11: return "It used too much memory"
            case 12: return "Its script has a mistake"
            case 13: return "It asked for too much at once"
            default: break
            }
        }
        return code == 0 ? "It finished by itself" : "It stopped with error \(code)"
    }

    public func stop() {
        generation += 1
        if let process {
            send(["type": "stop"])
            try? input?.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if process.isRunning { process.terminate() } }
        }
        inside?.stop()
        process = nil
        input = nil
        status = .off
        pages = [:]
        alert = nil
    }

    /// "24" or "12", how the person likes to see the time
    public var hours = "24"
    public func refresh(_ page: String) {
        if let inside { return inside.refresh(page, hours: hours) }
        send(["type": "refresh", "page": page, "hours": hours])
    }
    /// The page is nil for a key it asked to have from everywhere
    /// `confirmed` only once the person has typed the code
    public func press(_ key: String, on page: String?, confirmed: Bool = false) {
        if let inside { return inside.press(key) }
        var message: [String: Any] = ["type": "key", "page": page ?? NSNull(), "key": key]
        if confirmed { message["confirmed"] = true }
        send(message)
    }

    private func send(_ message: [String: Any]) {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0a)
        let written = data.withUnsafeBytes { write(input.fileDescriptor, $0.baseAddress, $0.count) }
        if written < 0, errno == EAGAIN, log.last != Self.stuck { note(Self.stuck) }
    }

    /// Hand over whole lines on the main thread. A line over 1 MB is dropped.
    private nonisolated func read(_ handle: FileHandle, line: @escaping @MainActor (String) -> Void) {
        let buffer = LineBuffer()
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            let lines = buffer.add(data)
            if !lines.isEmpty { Task { @MainActor in lines.forEach(line) } }
        }
    }

    static let stuck = "It has stopped reading its messages"

    private struct Message: Decodable { var type: String; var page: String?; var content: PageContent?; var text: String?; var sound: Bool? }

    private func receive(_ line: String) {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else { return note("Not understood: \(line.prefix(200))") }
        switch message.type {
        case "page":
            guard let page = message.page, let content = message.content, manifest.pages.contains(where: { $0.id == page }) else { return note("A page message needs a known page and its content") }
            pages[page] = content
            onUpdate(page)
        case "home": onHome()
        case "alert":
            change(alert: message.text.flatMap { $0.isEmpty ? nil : $0 }, sound: message.sound == true)
        case "log": note(message.text ?? "")
        default: note("Unknown message type: \(message.type)")
        }
    }

    private func change(alert new: String?, sound: Bool) {
        guard new != alert else { return }
        alert = new
        onAlert(new != nil && sound)
    }

    /// The alert has been seen
    public func clearAlert() { alert = nil }

    private func note(_ text: String) {
        log.append(text)
        if log.count > 200 { log.removeFirst(100) }
    }
}

final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    func add(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let end = pending.firstIndex(of: 0x0a) {
            lines.append(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
            pending = Data(pending[(end + 1)...])
        }
        if pending.count > 1_000_000 { pending = Data() }
        return lines.filter { !$0.isEmpty }
    }
}
