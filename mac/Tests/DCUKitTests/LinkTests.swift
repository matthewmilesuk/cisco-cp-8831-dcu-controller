import CryptoKit
import Foundation
import Testing
@testable import DCUKit

/// Builds .zip files, right and wrong
struct ZipMaker {
    struct Item { var name: String; var data = Data("x".utf8); var mode = 0o100644; var claims: Int?; var flags = 0; var packed: Data? }
    static func make(_ items: [Item]) -> Data {
        func le(_ value: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        var out = Data(), list = Data()
        for item in items {
            let name = Data(item.name.utf8), body = item.packed ?? item.data
            let middle = le(item.flags, 2) + le(item.packed == nil ? 0 : 8, 2) + le(0, 4) + le(Int(Zip.crc([UInt8](item.data))), 4) + le(body.count, 4) + le(item.claims ?? item.data.count, 4) + le(name.count, 2) + le(0, 2)
            list += le(0x02014b50, 4) + le(0x0314, 2) + le(20, 2) + middle + le(0, 2) + le(0, 2) + le(0, 2) + le(item.mode << 16, 4) + le(out.count, 4) + name
            out += le(0x04034b50, 4) + le(20, 2) + middle + name + body
        }
        return out + list + le(0x06054b50, 4) + le(0, 4) + le(items.count, 2) + le(items.count, 2) + le(list.count, 4) + le(out.count, 4) + le(0, 2)
    }
}

private let manifest = Data(#"{"id":"linked","name":"Linked","summary":"","version":"1","script":"plugin.js","hosts":["api.example.com"],"pages":[{"id":"p","name":"P"}]}"#.utf8)
private let script = Data("log('hello')".utf8)

@Suite struct LinkTests {
    func fetch(_ replies: [String: Data], from link: String = "https://example.com/a.zip") async throws -> FoundPlugin {
        try await PluginLink.fetch(link) { url, limit in
            guard let data = replies[url.absoluteString] else { throw PlainError("nothing at \(url)") }
            guard data.count <= limit else { throw PlainError("too big") }
            return (data, url)
        }
    }
    func zipped(_ items: [ZipMaker.Item]) async throws -> FoundPlugin { try await fetch(["https://example.com/a.zip": ZipMaker.make(items)]) }
    let good = [ZipMaker.Item(name: "plugin.json", data: manifest), .init(name: "plugin.js", data: script)]

    @Test func aZip() async throws {
        for prefix in ["", "linked-main/", "a/b/"] {
            let found = try await zipped([.init(name: "\(prefix)art/", data: Data(), mode: 0o040755)] + good.map { .init(name: prefix + $0.name, data: $0.data) }
                + [.init(name: "\(prefix)art/tool", mode: 0o100755), .init(name: "__MACOSX/._x"), .init(name: "\(prefix).DS_Store")])
            #expect(found.manifest.name == "Linked" && found.manifest.places == ["api.example.com"] && found.source == "https://example.com/a.zip")
            #expect(try FileManager.default.subpathsOfDirectory(atPath: found.folder.path).sorted() == ["art", "art/tool", "plugin.js", "plugin.json"])
            #expect(FileManager.default.isExecutableFile(atPath: found.folder.appending(path: "art/tool").path) && !FileManager.default.isExecutableFile(atPath: found.folder.appending(path: "plugin.js").path))
            found.discard()
            #expect(!FileManager.default.fileExists(atPath: found.folder.path))
        }
    }

    /// Made by the Mac's own tool, so packed properly
    @Test func aRealZip() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        let inside = folder.appending(path: "linked")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try manifest.write(to: inside.appending(path: "plugin.json"))
        try Data(String(repeating: "// a long comment\n", count: 2000).utf8).write(to: inside.appending(path: "plugin.js"))
        let zip = folder.appending(path: "a.zip"), ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", inside.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        let found = try await fetch(["https://example.com/a.zip": Data(contentsOf: zip)])
        #expect(try Data(contentsOf: found.folder.appending(path: "plugin.js")).count == 36000)
        found.discard()
    }

    @Test func badZipsAreRefused() async throws {
        for name in ["../evil", "/etc/evil", "a/../../evil", "a//b", "./a", "a\\..\\b", "a\nb", "a:b", "..", String(repeating: "a/", count: 20) + "b"] {
            await #expect(throws: PlainError.self, "\(name)") { try await zipped(good + [.init(name: name)]) }
        }
        let bad: [(String, [ZipMaker.Item])] = [
            ("symlink", good + [.init(name: "link", data: Data("/etc/passwd".utf8), mode: 0o120777)]),
            ("the script is a symlink", [good[0], .init(name: "plugin.js", data: Data("/etc/passwd".utf8), mode: 0o120777)]),
            ("device", good + [.init(name: "device", mode: 0o020666)]),
            ("claims to be huge", good + [.init(name: "big", claims: 1 << 30)]),
            ("bigger than it claims", good + [.init(name: "big", data: Data(count: 5000), claims: 10)]),
            ("too many", good + (0..<200).map { .init(name: "f\($0)") }),
            ("password", good + [.init(name: "a", flags: 1)]),
            ("nonsense inside", good + [.init(name: "a", packed: Data("nonsense".utf8))]),
            ("same name twice", good + [.init(name: "PLUGIN.JS")]),
            ("a file that is also a folder", good + [.init(name: "a"), .init(name: "a/b")]),
            ("two plugins", good.map { .init(name: "a/" + $0.name, data: $0.data) } + good.map { .init(name: "b/" + $0.name, data: $0.data) }),
            ("no plugin", [.init(name: "readme.txt")]),
            ("no script", [good[0]]),
            ("bad json", [.init(name: "plugin.json", data: Data("{".utf8))]),
        ]
        for (why, items) in bad { await #expect(throws: (any Error).self, "\(why)") { try await zipped(items) } }
        let whole = ZipMaker.make(good)
        for data in [Data(), Data("<html>".utf8), whole.prefix(whole.count - 30), whole.dropFirst(40)] {
            await #expect(throws: PlainError.self) { try await fetch(["https://example.com/a.zip": Data(data)]) }
        }
        for i in whole.indices { var hurt = whole; hurt[i] ^= 0xff; (try? await fetch(["https://example.com/a.zip": hurt]))?.discard() }   // must not crash
    }

    @Test func links() throws {
        #expect(try PluginLink.place(" https://example.com/x/a.ZIP?key=1 ") == .zip(URL(string: "https://example.com/x/a.ZIP?key=1")!))
        #expect(try PluginLink.place("https://github.com/a/b/tree/main/plugins/my%20one/") == .gitHub(owner: "a", repository: "b", version: "main", path: ["plugins", "my one"]))
        #expect(try PluginLink.place("https://github.com/a/b") == .gitHub(owner: "a", repository: "b", version: "HEAD", path: []))
        #expect(try PluginLink.place("https://github.com/a/b/releases/download/v1/p.zip") == .zip(URL(string: "https://github.com/a/b/releases/download/v1/p.zip")!))
        for link in ["", "hello", "http://example.com/a.zip", "file:///tmp/a.zip", "ftp://example.com/a.zip", "https://me:pw@example.com/a.zip", "https://example.com/a", "https://github.com/a", "https://github.com/a/b/blob/main/plugin.json",
                     "https://github.com.example.com/a/b", "https://github.com/a/b/tree/main/%2e%2e/x", "https://github.com/a/b/tree/main/x%2F..%2Fy"] {
            #expect(throws: PlainError.self, "\(link)") { try PluginLink.place(link) }
        }
    }

    func sha(_ data: Data) -> String { Insecure.SHA1.hash(data: Data("blob \(data.count)\0".utf8) + data).map { String(format: "%02x", $0) }.joined() }
    func gitHub(mode: String = "100644", path: String = "plugin.js", size: Int? = nil, sent: Data? = nil) -> [String: Data] {
        let list = #"{"truncated":false,"tree":[{"path":"art","mode":"040000","type":"tree","sha":"0"},{"path":"plugin.json","mode":"100644","type":"blob","sha":"\#(sha(manifest))","size":\#(manifest.count)},{"path":"\#(path)","mode":"\#(mode)","type":"\#(mode == "160000" ? "commit" : "blob")","sha":"\#(sha(script))","size":\#(size ?? script.count)}]}"#
        return ["https://api.github.com/repos/a/b/git/trees/main%3Aplugins%2Fmy%20one?recursive=1": Data(list.utf8),
                "https://raw.githubusercontent.com/a/b/main/plugins/my%20one/plugin.json": manifest,
                "https://raw.githubusercontent.com/a/b/main/plugins/my%20one/plugin.js": sent ?? script]
    }
    let folderLink = "https://github.com/a/b/tree/main/plugins/my%20one"

    @Test func aGitHubFolder() async throws {
        let found = try await fetch(gitHub(), from: folderLink)
        #expect(found.manifest.id == "linked" && found.source == "https://github.com/a/b/tree/main/plugins/my one")
        #expect(try Data(contentsOf: found.folder.appending(path: "plugin.js")) == script)
        found.discard()
        for (why, replies) in [("symlink", gitHub(mode: "120000")), ("another repository", gitHub(mode: "160000")), ("path trick", gitHub(path: "../plugin.js")), ("huge", gitHub(size: 1 << 30)), ("changed", gitHub(sent: Data("log('other!')".utf8)))] {
            await #expect(throws: PlainError.self, "\(why)") { try await fetch(replies, from: folderLink) }
        }
    }

    /// The only test that uses the internet, so it only runs when asked: SOFTKEY_LIVE=1 scripts/test.sh
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOFTKEY_LIVE"] != nil))
    func forReal() async throws {
        let repository = "https://github.com/matthewmilesuk/cisco-cp-8831-dcu-controller"
        let folder = try await PluginLink.fetch("\(repository)/tree/dev/plugins/optional/servers")
        #expect(folder.manifest.id == "servers")
        folder.discard()
        // The whole repository, which GitHub sends from elsewhere. It has several plugins, so it is refused after it was read.
        await #expect(throws: PlainError.self) { try await PluginLink.fetch("\(repository)/tree/dev") }
        await #expect(throws: PlainError.self) { try await PluginLink.fetch("\(repository)/tree/nothing-here/x") }
        do { _ = try await PluginLink.fetch("\(repository)/archive/refs/heads/dev.zip"); Issue.record("took several plugins") } catch { print("zip:", error.localizedDescription) }
        await #expect(throws: PlainError.self) { try await PluginLink.download(URL(string: "https://github.com/robots.txt")!, limit: 10) }
    }
}
