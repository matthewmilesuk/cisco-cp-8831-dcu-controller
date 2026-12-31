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
    public var run: [String]            // the command, run from the plugin's own folder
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
        guard !manifest.run.isEmpty, !manifest.pages.isEmpty else { throw PlainError("The plugin needs a command to run and at least one page.") }
        return manifest
    }
}

/// One plugin, running as its own program. It reads and writes lines of JSON. See plugins/README.md.
@MainActor @Observable
public final class Plugin: Identifiable {
    public enum Status: Equatable { case off, running, stopped(String) }

    public let manifest: Manifest
    public let folder: URL
    public let isBuiltIn: Bool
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

    public init(folder: URL, isBuiltIn: Bool) throws {
        self.folder = folder
        self.isBuiltIn = isBuiltIn
        manifest = try Manifest.load(from: folder)
    }

    public func start(settings: [String: String]) {
        stop()
        generation += 1
        let mine = generation
        let process = Process(), toPlugin = Pipe(), fromPlugin = Pipe(), errors = Pipe()
        // Through env, so "python3" is found on the path. A file in the folder comes first.
        let own = folder.appending(path: manifest.run[0])
        if FileManager.default.isExecutableFile(atPath: own.path) {
            process.executableURL = own
            process.arguments = Array(manifest.run.dropFirst())
        } else {
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = manifest.run
        }
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_GB.UTF-8"]
        process.standardInput = toPlugin
        process.standardOutput = fromPlugin
        process.standardError = errors

        read(fromPlugin.fileHandleForReading) { [weak self] line in if self?.generation == mine { self?.receive(line) } }
        read(errors.fileHandleForReading) { [weak self] line in if self?.generation == mine { self?.note(line) } }
        process.terminationHandler = { [weak self] ended in
            let code = ended.terminationStatus
            Task { @MainActor in
                guard let self, self.generation == mine else { return }
                self.process = nil
                self.input = nil
                self.alert = nil
                self.status = .stopped(code == 0 ? "It finished by itself" : "It stopped with error \(code)")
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
            send(["type": "start", "settings": settings])
            manifest.pages.forEach { refresh($0.id) }
        } catch { status = .stopped(error.localizedDescription) }
    }

    public func stop() {
        generation += 1
        if let process {
            send(["type": "stop"])
            try? input?.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if process.isRunning { process.terminate() } }
        }
        process = nil
        input = nil
        status = .off
        pages = [:]
        alert = nil
    }

    /// "24" or "12", how the person likes to see the time
    public var hours = "24"
    public func refresh(_ page: String) { send(["type": "refresh", "page": page, "hours": hours]) }
    public func press(_ key: String, on page: String) { send(["type": "key", "page": page, "key": key]) }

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
            let new = message.text.flatMap { $0.isEmpty ? nil : $0 }
            guard new != alert else { return }
            alert = new
            onAlert(new != nil && message.sound == true)
        case "log": note(message.text ?? "")
        default: note("Unknown message type: \(message.type)")
        }
    }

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
