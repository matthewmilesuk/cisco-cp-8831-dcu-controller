import CryptoKit
import Foundation

/// A newer version, which has been checked to be ours
public struct Update: Equatable, Sendable {
    public var version: String, notes: String
    var file: String, sha256: String, size: Int
    #if DEBUG
    /// For pictures
    public static let example = Update(version: "0.7.0", notes: "Example notes. Home Assistant can now dim lights, and the clock is easier to read.", file: "", sha256: "", size: 0)
    #endif
}

/// Looks for a newer version in this project's releases. The rules are the same on every kind of computer:
/// nothing is believed until its signature is checked, and it only ever goes up a version.
public struct Updates: Sendable {
    public enum Found: Equatable, Sendable { case notSetUp, nothingYet, latest, newer(Update) }
    typealias Get = @Sendable (URL, _ limit: Int) async throws -> Download.Reply

    /// The public half of the key that signs releases
    static let key = "3rK5kyo8k8Ly9hy/9rR3XqQnc8uijf6Pj5qSwKJnsxI="
    static let address = URL(string: "https://github.com/matthewmilesuk/cisco-cp-8831-dcu-controller/releases/latest/download/")!
    static let biggest = 100 << 20

    let key: String, address: URL
    let get: Get

    /// The real one. A debug build can be pointed at a test folder and key, but a release build can't.
    public static var standard: Updates {
        #if DEBUG
        let given = ProcessInfo.processInfo.environment
        if let key = given["SOFTKEY_TEST_KEY"], let address = given["SOFTKEY_TEST_ADDRESS"].flatMap({ URL(string: $0) }) {
            return Updates(key: key, address: address) { url, limit in
                try await Download.get(url, limit: limit, seconds: 600) { $0.host() == address.host() }
            }
        }
        #endif
        return Updates(key: key, address: address) { url, limit in try await Download.get(url, limit: limit, seconds: 600, isAllowed: isGitHub) }
    }

    @Sendable static func isGitHub(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    private struct List: Decodable {
        struct One: Decodable { var version: String; var file: String; var sha256: String; var size: Int; var needs: String?; var notes: String? }
        var format: Int
        var platforms: [String: One]
    }

    static let unsigned = PlainError("This update isn’t signed properly, so it wasn’t installed.")
    static let unreachable = PlainError("Couldn’t reach GitHub.")

    // MARK: Looking

    public func look(installed: String, system: String) async throws -> Found {
        guard !key.isEmpty else { return .notSetUp }
        guard let list = try await fetch("softkey-updates.json", limit: 64 << 10) else { return .nothingYet }
        guard let signature = try await fetch("softkey-updates.json.sig", limit: 1 << 10) else { throw Self.unsigned }
        guard isOurs(list, signature: signature) else { throw Self.unsigned }

        // From here on it's ours, but a mistake could still have been made
        struct Format: Decodable { var format: Int }
        let wrong = PlainError("The list of updates isn’t right. Try again later.")
        guard let format = try? JSONDecoder().decode(Format.self, from: list) else { throw wrong }
        guard format.format == 1 else { throw PlainError("This version is too old to update itself. Download the new one from the project’s page.") }
        guard let all = try? JSONDecoder().decode(List.self, from: list) else { throw wrong }
        guard let mac = all.platforms["mac"] else { return .nothingYet }
        guard let new = Self.numbers(mac.version), let old = Self.numbers(installed), mac.file.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._-]*\.dmg/#) != nil,
              mac.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil, (1...Self.biggest).contains(mac.size) else { throw wrong }
        guard Self.isHigher(new, than: old) else { return .latest }
        if let needs = mac.needs {
            guard let least = Self.numbers(needs), let now = Self.numbers(system) else { throw wrong }
            if Self.isHigher(least, than: now) { throw PlainError("\(mac.version) is out, but it needs macOS \(needs).") }
        }
        return .newer(Update(version: mac.version, notes: String((mac.notes ?? "").prefix(500)), file: mac.file, sha256: mac.sha256, size: mac.size))
    }

    func isOurs(_ data: Data, signature: Data) -> Bool {
        guard let raw = Data(base64Encoded: key), let ours = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let signature = Data(base64Encoded: String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)), signature.count == 64 else { return false }
        return ours.isValidSignature(signature, for: data)
    }

    /// "0.10.2" as numbers, or nil if it's anything else
    static func numbers(_ version: String) -> [Int]? {
        guard version.wholeMatch(of: #/[0-9]{1,6}(\.[0-9]{1,6}){1,3}/#) != nil else { return nil }
        return version.split(separator: ".").compactMap { Int($0) }
    }
    static func isHigher(_ one: [Int], than other: [Int]) -> Bool {
        for i in 0..<max(one.count, other.count) {
            let a = i < one.count ? one[i] : 0, b = i < other.count ? other[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// Nil if it isn't there
    private func fetch(_ name: String, limit: Int) async throws -> Data? {
        let reply: Download.Reply
        do { reply = try await get(address.appending(path: name), limit) }
        catch is Download.TooBig { throw Self.unsigned }
        catch { throw Self.unreachable }
        if reply.status == 404 { return nil }
        guard reply.status == 200 else { throw Self.unreachable }
        return reply.data
    }

    // MARK: Downloading

    /// Puts the disk image in the folder, once it's sure it's the right one
    public func download(_ update: Update, to folder: URL) async throws -> URL {
        let changed = PlainError("The download isn’t what it should be, so it wasn’t installed.")
        let reply: Download.Reply
        do { reply = try await get(address.appending(path: update.file), update.size) }
        catch is Download.TooBig { throw changed }
        catch { throw Self.unreachable }
        guard reply.status == 200 else { throw Self.unreachable }
        guard reply.data.count == update.size, SHA256.hash(data: reply.data).map({ String(format: "%02x", $0) }).joined() == update.sha256 else { throw changed }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appending(path: update.file)
        try reply.data.write(to: place, options: .atomic)
        return place
    }
}
