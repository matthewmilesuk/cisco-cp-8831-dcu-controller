import CryptoKit
import Foundation
import Testing
@testable import DCUKit

/// None of these use the internet or the real key
@Suite struct UpdateTests {
    let key = Curve25519.Signing.PrivateKey()
    let image = Data("pretend disk image".utf8)

    func list(version: String = "0.7.0", file: String = "Softkey-0.7.0.dmg", needs: String = "26.0", format: Int = 1, size: Int? = nil, platform: String = "mac") -> Data {
        let sum = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        return Data(#"{"format":\#(format),"platforms":{"\#(platform)":{"version":"\#(version)","file":"\#(file)","sha256":"\#(sum)","size":\#(size ?? image.count),"needs":"\#(needs)","notes":"Better kettles"}}}"#.utf8)
    }
    func signed(_ data: Data, by other: Curve25519.Signing.PrivateKey? = nil) -> Data { Data((try! (other ?? key).signature(for: data).base64EncodedString() + "\n").utf8) }

    /// A pretend release page. A file that isn't there is a 404.
    func updates(_ files: [String: Data], key: String? = nil, broken: (any Error)? = nil, status: Int? = nil) -> Updates {
        let address = URL(string: "https://example.com/latest/")!
        return Updates(key: key ?? self.key.publicKey.rawRepresentation.base64EncodedString(), address: address) { url, limit in
            if let broken { throw broken }
            guard url.absoluteString.hasPrefix(address.absoluteString), let data = files[url.lastPathComponent] else { return .init(status: status ?? 404, data: Data(), from: url) }
            if data.count > limit { throw Download.TooBig() }
            return .init(status: status ?? 200, data: data, from: url)
        }
    }
    func look(_ list: Data, signature: Data? = nil, installed: String = "0.6.0") async throws -> Updates.Found {
        try await updates(["softkey-updates.json": list, "softkey-updates.json.sig": signature ?? signed(list)]).look(installed: installed, system: "27.0.1")
    }
    func why(_ work: () async throws -> Any) async -> String { do { return "worked: \(try await work())" } catch { return error.localizedDescription } }

    @Test func aGoodUpdate() async throws {
        let list = list(), all = updates(["softkey-updates.json": list, "softkey-updates.json.sig": signed(list), "Softkey-0.7.0.dmg": image])
        guard case .newer(let update) = try await all.look(installed: "0.6.0", system: "27.0.1") else { Issue.record("no update"); return }
        #expect(update.version == "0.7.0" && update.notes == "Better kettles")
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        #expect(try await Data(contentsOf: all.download(update, to: folder)) == image)
    }

    @Test func onlyEverUp() async throws {
        for (version, found) in [("0.6.0", "0.6.0"), ("0.5.9", "0.6.0"), ("0.6", "0.6.0"), ("0.6.0", "0.10.0"), ("0.9.9", "1.0")] { #expect(try await look(list(version: version), installed: found) == .latest, "\(version) after \(found)") }
        for (version, found) in [("0.6.1", "0.6.0"), ("0.10.0", "0.9.0"), ("1.0", "0.9.9"), ("0.6.0.1", "0.6.0")] {
            guard case .newer = try await look(list(version: version), installed: found) else { Issue.record("\(version) after \(found)"); continue }
        }
    }

    @Test func aWrongSignature() async throws {
        let list = list(), unsigned = "This update isn’t signed properly, so it wasn’t installed."
        var altered = list; altered[altered.count - 5] ^= 1
        #expect(await why { try await look(list, signature: signed(list, by: .init())) } == unsigned)
        #expect(await why { try await look(altered, signature: signed(list)) } == unsigned)
        for nonsense in ["", "hello", String(repeating: "A", count: 88), signed(list).base64EncodedString()] { #expect(await why { try await look(list, signature: Data(nonsense.utf8)) } == unsigned, "\(nonsense)") }
        #expect(await why { try await updates(["softkey-updates.json": list]).look(installed: "0.6.0", system: "27.0") } == unsigned)
        #expect(await why { try await look(Data(count: 100_000)) } == unsigned)       // too big to be real
        // An unsigned list isn't even read, however broken it is
        #expect(await why { try await look(Data("{".utf8), signature: signed(list)) } == unsigned)
    }

    @Test func aChangedFile() async throws {
        let list = list(), changed = "The download isn’t what it should be, so it wasn’t installed."
        guard case .newer(let update) = try await look(list) else { Issue.record("no update"); return }
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)")
        var other = image; other[3] ^= 1
        for data in [other, image.dropLast(), image + [0], Data()] { #expect(await why { try await updates([update.file: Data(data)]).download(update, to: folder) } == changed) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))       // nothing is left behind
    }

    @Test func nothingThereOrNoNetwork() async throws {
        #expect(try await updates([:]).look(installed: "0.6.0", system: "27.0") == .nothingYet)
        #expect(try await look(list(platform: "linux")) == .nothingYet)
        #expect(await why { try await updates([:], broken: URLError(.notConnectedToInternet)).look(installed: "0.6.0", system: "27.0") } == "Couldn’t reach GitHub.")
        for status in [302, 403, 500] { #expect(await why { try await updates([:], status: status).look(installed: "0.6.0", system: "27.0") } == "Couldn’t reach GitHub.") }
        #expect(try await updates(["softkey-updates.json": list()], key: "").look(installed: "0.6.0", system: "27.0") == .notSetUp)
    }

    @Test func signedButWrong() async throws {
        for bad in [list(file: "../Softkey.dmg"), list(file: "a/b.dmg"), list(file: ".dmg"), list(file: "x.pkg"), list(version: "1.0-beta"), list(version: "1"), list(version: "-1.0"), list(size: 0), list(size: 1 << 40), Data("{\"format\":1}".utf8), Data("{".utf8)] {
            #expect(await why { try await look(bad) } == "The list of updates isn’t right. Try again later.")
        }
        #expect(await why { try await look(list(format: 2)) }.hasPrefix("This version is too old"))
        #expect(await why { try await look(list(needs: "28.0")) } == "0.7.0 is out, but it needs macOS 28.0.")
    }

    @Test func onlyGitHub() {
        for good in ["https://github.com/a", "https://objects.githubusercontent.com/a", "https://release-assets.githubusercontent.com/a?b"] { #expect(Updates.isGitHub(URL(string: good)!)) }
        for bad in ["http://github.com/a", "https://github.com.example.com/a", "https://examplegithubusercontent.com/a", "https://example.com/github.com"] { #expect(!Updates.isGitHub(URL(string: bad)!)) }
        #expect(Updates.isGitHub(Updates.address) && Updates.standard.address == Updates.address)
    }

    // MARK: Changing places

    /// A pretend app, properly signed, that says it's this version
    func app(_ version: String, at place: URL, id: String = "test.softkey") throws {
        let files = FileManager.default
        try files.createDirectory(at: place.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try files.copyItem(at: URL(filePath: "/usr/bin/true"), to: place.appending(path: "Contents/MacOS/Softkey"))
        let plist = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Softkey", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: place.appending(path: "Contents/Info.plist"))
        try tool("/usr/bin/codesign", "--force", "--sign", "-", place.path)
    }
    func tool(_ program: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw PlainError("\(program) failed") }
    }
    func version(_ app: URL) -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
    func place() throws -> (folder: URL, old: URL, new: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "softkey-tests-\(UUID().uuidString)").resolvingSymlinksInPath()
        let old = folder.appending(path: "Apps/My Softkey.app"), new = folder.appending(path: "image/Softkey.app")
        try app("0.6.0", at: old); try app("0.7.0", at: new)
        return (folder, old, new)
    }
    func beside(_ app: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path))?.sorted() ?? [] }

    @Test func swappingFromADiskImage() throws {
        let (folder, old, new) = try place(), image = folder.appending(path: "a.dmg")
        try tool("/usr/bin/hdiutil", "create", "-quiet", "-srcfolder", new.deletingLastPathComponent().path, "-format", "UDZO", image.path)
        #expect(Swap.isPossible(for: old))
        // As on a Mac without the new way
        let missing = Swap.Opener(program: "/usr/bin/false", force: "") { _, _ in [] } close: { _ in [] }
        #expect(Swap.Opener.diskutil.open("a.dmg", "/m") == ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", "/m", "a.dmg"])
        let swap = try Swap.prepare(image: image, version: "0.7.0", for: old, openers: [missing, .hdiutil])
        #expect(version(old) == "0.6.0")        // not yet
        try swap.perform()
        #expect(version(old) == "0.7.0" && version(swap.other) == "0.6.0")
        guard case .updated(let after)? = Swap.ending(of: ["Softkey", "--updated", swap.folder.path], app: old) else { Issue.record("not recognised"); return }
        after.arrived()
        #expect(after.settle() && !after.settle() && beside(old) == ["My Softkey.app"])
    }

    @Test func theWrongAppInside() throws {
        let (folder, old, new) = try place()
        #expect(throws: PlainError.self) { try Swap.prepare(new: new, version: "0.8.0", for: old) }
        let stranger = folder.appending(path: "other/Softkey.app")
        try app("0.7.0", at: stranger, id: "someone.else")
        #expect(throws: PlainError.self) { try Swap.prepare(new: stranger, version: "0.7.0", for: old) }
        try Data("changed".utf8).write(to: new.appending(path: "Contents/Info.plist.extra"))
        #expect(throws: (any Error).self) { try Swap.prepare(new: new, version: "0.7.0", for: old) }
        #expect(throws: (any Error).self) { try Swap.prepare(new: folder.appending(path: "nothing.app"), version: "0.7.0", for: old) }
        #expect(throws: (any Error).self) { try Swap.prepare(image: old.appending(path: "Contents/Info.plist"), version: "0.7.0", for: old, openers: [.hdiutil]) }
        #expect(version(old) == "0.6.0" && beside(old) == ["My Softkey.app"])
    }

    @Test func whereItCannotBeReplaced() throws {
        let (_, old, new) = try place(), files = FileManager.default, parent = old.deletingLastPathComponent().path
        #expect(!Swap.isPossible(for: URL(filePath: "/private/var/folders/x/AppTranslocation/y/d/Softkey.app")) && !Swap.isPossible(for: URL(filePath: "/System/Applications/Clock.app")))
        let swap = try Swap.prepare(new: new, version: "0.7.0", for: old)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
        #expect(!Swap.isPossible(for: old))
        #expect(throws: (any Error).self) { try Swap.prepare(new: new, version: "0.7.0", for: old) }
        #expect(throws: PlainError.self) { try swap.perform() }     // it became read-only halfway through
        #expect(version(old) == "0.6.0")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent)
        try files.removeItem(at: swap.other)                        // or the new one has vanished
        #expect(throws: PlainError.self) { try swap.perform() }
        #expect(version(old) == "0.6.0")
    }

    @Test func onlyOurOwnFolderIsTidied() throws {
        let (folder, old, _) = try place()
        let elsewhere = folder.appending(path: "\(Swap.prefix)x"), plain = old.deletingLastPathComponent().appending(path: "Documents")
        for one in [elsewhere, plain] { try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true) }
        for path in [elsewhere.path, plain.path, "/", "", old.deletingLastPathComponent().path + "/\(Swap.prefix)gone", old.deletingLastPathComponent().path + "/\(Swap.prefix)x/.."] {
            #expect(Swap.ending(of: ["Softkey", "--updated", path], app: old) == nil, "\(path)")
        }
        #expect(Swap.ending(of: ["Softkey", "--updated"], app: old) == nil && Swap.ending(of: ["Softkey"], app: old) == nil)
    }

    /// The watcher's own steps, with `open` made harmless
    @Test func aNewVersionThatNeverStartsIsPutBack() throws {
        let (_, old, new) = try place(), swap = try Swap.prepare(new: new, version: "0.7.0", for: old)
        try swap.perform()
        try tool("/bin/sh", "-c", Swap.watch.replacingOccurrences(of: "/usr/bin/open", with: ":"), "test", "999999", old.path, swap.folder.path, "1")
        #expect(version(old) == "0.6.0" && version(swap.folder.appending(path: "failed.app")) == "0.7.0")
        #expect(!swap.settle())         // too late to change its mind
        guard case .failed(let after)? = Swap.ending(of: ["Softkey", "--update-failed", swap.folder.path], app: old) else { Issue.record("not recognised"); return }
        after.discard()
        #expect(beside(old) == ["My Softkey.app"])
    }

    @Test func aNewVersionThatStartsIsLeftAlone() throws {
        let (_, old, new) = try place(), swap = try Swap.prepare(new: new, version: "0.7.0", for: old)
        try swap.perform()
        #expect(swap.settle())
        try tool("/bin/sh", "-c", Swap.watch.replacingOccurrences(of: "/usr/bin/open", with: ":"), "test", "999999", old.path, swap.folder.path, "1")
        #expect(version(old) == "0.7.0" && beside(old) == ["My Softkey.app"])
    }
}
