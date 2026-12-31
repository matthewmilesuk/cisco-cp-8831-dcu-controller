import CryptoKit
import Foundation

struct PluginFile: Equatable { var path: [String]; var data: Data; var isExecutable = false }

/// A plugin is small. Anything bigger isn't one.
struct Limits {
    var download = 5 << 20, file = 5 << 20, total = 20 << 20, files = 200
    func check(files: Int, size: Int, total: Int, name: String) throws {
        guard files <= self.files else { throw PlainError("It has over \(self.files) files, which is too many for a plugin.") }
        guard size <= file, total <= self.total else { throw PlainError("“\(name)” makes it too big for a plugin.") }
    }
}

enum SafePath {
    /// Split a path into its parts, refusing any that could end up outside the plugin's own folder
    static func check(_ path: String) throws -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let fine = parts.count <= 12 && parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.utf8.count <= 200 && !part.unicodeScalars.contains { $0.value < 32 || $0.value == 127 || "\\:".unicodeScalars.contains($0) }
        }
        guard fine else { throw PlainError("“\(path.prefix(80))” isn't a safe file name.") }
        return parts
    }
}

/// A plugin fetched from a link, waiting in a folder of its own until you say yes
public struct FoundPlugin: Sendable {
    public let manifest: Manifest
    public let folder: URL
    public let source: String       // where it really came from
    public init(manifest: Manifest, folder: URL, source: String) { self.manifest = manifest; self.folder = folder; self.source = source }
    public func discard() { try? FileManager.default.removeItem(at: folder) }
}

/// Gets a plugin from a link to a .zip, or to a folder on GitHub. Nothing in it is run.
public enum PluginLink {
    enum Place: Equatable { case zip(URL), gitHub(owner: String, repository: String, version: String, path: [String]) }
    typealias Get = (URL, _ limit: Int) async throws -> (data: Data, from: URL)

    public static func fetch(_ link: String) async throws -> FoundPlugin { try await fetch(link, get: download) }

    static func fetch(_ link: String, get: Get) async throws -> FoundPlugin {
        let files: [PluginFile], source: String
        switch try place(link) {
        case .zip(let url):
            let (data, from) = try await get(url, Limits().download)
            files = try Zip.read(data)
            // GitHub, for one, keeps its downloads elsewhere
            source = from.host() == url.host() ? plain(url) : "\(plain(url)), which sent it from \(from.host() ?? "elsewhere")"
        case .gitHub(let owner, let repository, let version, let path):
            files = try await gitHub(owner, repository, version, path, get: get)
            source = (["https://github.com", owner, repository] + (version == "HEAD" ? [] : ["tree", version] + path)).joined(separator: "/")
        }
        return try unpack(files, source: source)
    }

    private static func plain(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = nil          // it may hold a key
        parts?.fragment = nil
        return parts?.string ?? ""
    }

    static func place(_ link: String) throws -> Place {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host()?.lowercased(), !host.isEmpty else { throw PlainError("That isn't a link.") }
        try check(url)
        if url.pathExtension.lowercased() == "zip" { return .zip(url) }
        guard host == "github.com" || host == "www.github.com" else { throw PlainError("Use a link to a .zip file, or to a folder on GitHub.") }
        let parts = try SafePath.check(url.path().split(separator: "/").map { $0.removingPercentEncoding ?? "" }.joined(separator: "/"))
        let name = #/[A-Za-z0-9._-]+/#
        guard parts.count >= 2, parts[0].wholeMatch(of: name) != nil, parts[1].wholeMatch(of: name) != nil else { throw PlainError("That GitHub link doesn't go to a folder.") }
        if parts.count == 2 { return .gitHub(owner: parts[0], repository: parts[1], version: "HEAD", path: []) }
        guard parts.count >= 4, parts[2] == "tree" else { throw PlainError("That GitHub link doesn't go to a folder. Open the plugin's folder on GitHub and copy the address.") }
        return .gitHub(owner: parts[0], repository: parts[1], version: parts[3], path: Array(parts.dropFirst(4)))
    }

    static func check(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else { throw PlainError("Only https links can be used, so nobody can change the plugin on its way.") }
        guard url.user() == nil, url.password() == nil else { throw PlainError("That link has a name or password in it.") }
    }

    // MARK: GitHub

    private struct Tree: Decodable {
        struct Item: Decodable { var path: String; var mode: String; var type: String; var sha: String; var size: Int? }
        var tree: [Item]
        var truncated: Bool
    }

    private static func gitHub(_ owner: String, _ repository: String, _ version: String, _ path: [String], get: Get) async throws -> [PluginFile] {
        func url(_ host: String, _ parts: [String], query: String = "") throws -> URL {
            let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            guard let url = URL(string: "https://\(host)/" + parts.map { $0.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }.joined(separator: "/") + query) else { throw PlainError("That isn't a link.") }
            return url
        }
        // "main:plugins/hello" is git's own way to name a folder
        let name = path.isEmpty ? version : version + ":" + path.joined(separator: "/")
        let list = try await get(url("api.github.com", ["repos", owner, repository, "git", "trees", name], query: "?recursive=1"), 2 << 20).data
        guard let tree = try? JSONDecoder().decode(Tree.self, from: list) else { throw PlainError("GitHub's reply made no sense.") }
        let items = tree.tree.filter { $0.type != "tree" }
        guard !tree.truncated, tree.tree.contains(where: { $0.path == "plugin.json" }) else { throw PlainError("There is no plugin.json in that folder. Link to the plugin's own folder.") }

        // Check all of it before fetching any of it
        var total = 0
        for (i, item) in items.enumerated() {
            guard item.type == "blob", item.mode == "100644" || item.mode == "100755" else { throw PlainError("“\(item.path)” is a link to another file, which isn't allowed.") }
            _ = try SafePath.check(item.path)
            total += item.size ?? .max / 2
            try Limits().check(files: i + 1, size: item.size ?? .max, total: total, name: item.path)
        }
        var files: [PluginFile] = []
        for item in items {
            let parts = try SafePath.check(item.path)
            let data = try await get(url("raw.githubusercontent.com", [owner, repository, version] + path + parts), item.size ?? 0).data
            // The same contents GitHub listed, even if someone changed it meanwhile
            let sum = Insecure.SHA1.hash(data: Data("blob \(data.count)\0".utf8) + data).map { String(format: "%02x", $0) }.joined()
            guard sum == item.sha else { throw PlainError("“\(item.path)” changed while it was being fetched. Try again.") }
            files.append(PluginFile(path: parts, data: data, isExecutable: item.mode == "100755"))
        }
        return files
    }

    // MARK: Unpacking

    static func unpack(_ files: [PluginFile], source: String) throws -> FoundPlugin {
        // The plugin may be inside a folder, as it is in GitHub's own .zip files
        let manifests = files.filter { $0.path.last == "plugin.json" }.map { Array($0.path.dropLast()) }.sorted { $0.count < $1.count }
        guard let top = manifests.first else { throw PlainError("There is no plugin.json in it, so it isn't a plugin.") }
        guard manifests.filter({ $0.count == top.count }).count == 1 else { throw PlainError("It has more than one plugin in it. Use a link to just one.") }
        let mine = files.filter { $0.path.starts(with: top) }.map { PluginFile(path: Array($0.path.dropFirst(top.count)), data: $0.data, isExecutable: $0.isExecutable) }
        // Most Macs treat A and a as the same name
        guard Set(mine.map { $0.path.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased() }).count == mine.count else { throw PlainError("Two of its files have the same name.") }

        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-link-\(UUID().uuidString)")
        do {
            for file in mine {
                let place = file.path.reduce(folder) { $0.appending(component: $1) }
                try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: place, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: file.isExecutable ? 0o755 : 0o644], ofItemAtPath: place.path)
            }
            return try FoundPlugin(manifest: Manifest.load(from: folder), folder: folder, source: source)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error is DecodingError ? PlainError("Its plugin.json isn't right.") : error
        }
    }

    // MARK: Downloading

    private final class Watcher: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            newRequest.url.map { (try? check($0)) != nil } == true ? newRequest : nil
        }
    }

    @Sendable static func download(_ url: URL, limit: Int) async throws -> (data: Data, from: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration, delegate: Watcher(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, reply) = try await session.bytes(from: url)
        guard let reply = reply as? HTTPURLResponse, let from = reply.url else { throw PlainError("There was no reply.") }
        switch reply.statusCode {
        case 200: break
        case 300...399: throw PlainError("That link leads to one that isn't https, so it wasn't followed.")
        case 403 where url.host() == "api.github.com", 429: throw PlainError("GitHub has had too many requests from here. Try again in an hour.")
        case 404: throw PlainError("Nothing was found at that link. A private one can't be used.")
        default: throw PlainError("The website replied with error \(reply.statusCode).")
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= limit else { throw PlainError("It is too big for a plugin.") }
        }
        return (data, from)
    }
}
