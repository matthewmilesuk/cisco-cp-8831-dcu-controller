import Foundation
import Security

/// Puts a new copy of the app where the old one is, without admin rights.
///
/// The new one is made ready beside the old one, in a folder of its own, then the two change places
/// in one step, so there is never a moment without an app. The old one stays in that folder until
/// the new one has started. If it doesn't, they are put back.
public struct Swap: Sendable, Equatable {
    public let app: URL             // the app being replaced
    let folder: URL                 // beside it, for the other copy
    static let prefix = ".softkey-update-"
    var other: URL { folder.appending(path: "Softkey.app") }

    /// Whether this copy can be replaced. Not from the disk image, or from where macOS runs new downloads.
    public static func isPossible(for app: URL) -> Bool {
        let parent = app.deletingLastPathComponent().path
        let isReadOnly = (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? true
        return app.pathExtension == "app" && !isReadOnly && !app.path.contains("/AppTranslocation/") && access(parent, W_OK) == 0 && access(app.path, W_OK) == 0
    }

    // MARK: Making it ready

    /// Copy the app out of the disk image and check it's the right one. Nothing has been replaced yet.
    public static func prepare(image: URL, version: String, for app: URL) throws -> Swap { try prepare(image: image, version: version, for: app, openers: [.diskutil, .hdiutil]) }

    /// macOS 27 has a new way to open a disk image, and says the old one is on its way out. macOS 26 only has the old one.
    struct Opener: Sendable {
        let program: String, force: String
        let open: @Sendable (_ image: String, _ mount: String) -> [String], close: @Sendable (_ mount: String) -> [String]
        static let diskutil = Opener(program: "/usr/sbin/diskutil", force: "force") { ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", $1, $0] } close: { ["eject", $0] }
        static let hdiutil = Opener(program: "/usr/bin/hdiutil", force: "-force") { ["attach", $0, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", $1] } close: { ["detach", $0] }
    }

    static func prepare(image: URL, version: String, for app: URL, openers: [Opener]) throws -> Swap {
        let mount = FileManager.default.temporaryDirectory.appending(path: "softkey-image-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }        // only ever an empty folder by then
        guard let opener = openers.first(where: { run($0.program, $0.open(image.path, mount.path)) }) else { throw PlainError("The download couldn’t be opened.") }
        defer { if !run(opener.program, opener.close(mount.path)) { _ = run(opener.program, opener.close(mount.path) + [opener.force]) } }
        return try prepare(new: mount.appending(path: "Softkey.app"), version: version, for: app)
    }

    static func prepare(new: URL, version: String, for app: URL) throws -> Swap {
        let swap = Swap(app: app, folder: app.deletingLastPathComponent().appending(path: prefix + UUID().uuidString))
        do {
            try FileManager.default.createDirectory(at: swap.folder, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: new, to: swap.other)
            let was = info(app), now = info(swap.other)
            guard now["CFBundleIdentifier"] as? String == was["CFBundleIdentifier"] as? String, now["CFBundleShortVersionString"] as? String == version,
                  isWhole(swap.other) else { throw PlainError("The app inside the download isn’t what it should be, so it wasn’t installed.") }
            return swap
        } catch {
            swap.discard()
            throw error
        }
    }

    private static func info(_ app: URL) -> [String: Any] {
        (try? PropertyListSerialization.propertyList(from: Data(contentsOf: app.appending(path: "Contents/Info.plist")), format: nil)) as? [String: Any] ?? [:]
    }

    /// Nothing in it is missing or altered
    private static func isWhole(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSCheckAllArchitectures), nil) == errSecSuccess
    }

    private static func run(_ program: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: Changing places

    /// All or nothing: if this fails, the old app is still where it was
    public func perform() throws {
        guard renamex_np(other.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw PlainError("The new version couldn’t be put in place, so you still have the one you had. (\(String(cString: strerror(errno))))")
        }
    }

    public func discard() {
        guard folder.lastPathComponent.hasPrefix(Self.prefix) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Waits for this app to close, opens the new one, and puts the old one back if that hasn't started in time.
    /// Whoever makes the "decided" folder first settles it, so the two can't both act.
    static let watch = #"""
        old=$1 app=$2 folder=$3 seconds=$4
        tries=0
        while kill -0 "$old" 2>/dev/null && [ $tries -lt 60 ]; do sleep 0.5; tries=$((tries + 1)); done
        /usr/bin/open "$app" --args --updated "$folder"
        tries=0
        while [ $tries -lt $((seconds * 2)) ]; do
            { [ -d "$folder/decided" ] || [ ! -d "$folder" ]; } && exit 0
            sleep 0.5
            tries=$((tries + 1))
        done
        mkdir "$folder/decided" 2>/dev/null || exit 0
        new=$(cat "$folder/pid" 2>/dev/null)
        case $(ps -o comm= -p "${new:-0}" 2>/dev/null) in "$app"/*) kill -9 "$new"; sleep 1 ;; esac
        mv "$app" "$folder/failed.app" || exit 1
        mv "$folder/Softkey.app" "$app" || mv "$folder/failed.app" "$app"
        /usr/bin/open "$app" --args --update-failed "$folder"
        """#

    /// Close the app straight after this
    public func relaunch(seconds: Int = 30) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.watch, "softkey-update", "\(getpid())", app.path, folder.path, "\(seconds)"]
        process.currentDirectoryURL = URL(filePath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    // MARK: Afterwards, in whichever copy was opened

    public enum Ending: Sendable, Equatable { case updated(Swap), failed(Swap) }

    /// What the app was opened to finish, if anything. Only a folder of ours beside this app counts.
    public static func ending(of arguments: [String], app: URL) -> Ending? {
        guard let i = arguments.firstIndex(where: { $0 == "--updated" || $0 == "--update-failed" }), arguments.count > i + 1 else { return nil }
        let folder = URL(filePath: arguments[i + 1]).standardizedFileURL
        guard folder.lastPathComponent.hasPrefix(prefix), folder.deletingLastPathComponent().path == app.standardizedFileURL.deletingLastPathComponent().path,
              (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType == .typeDirectory else { return nil }
        let swap = Swap(app: app, folder: folder)
        return arguments[i] == "--updated" ? .updated(swap) : .failed(swap)
    }

    /// As soon as the new one is running, so it can be stopped if it goes no further
    public func arrived() { try? Data("\(getpid())".utf8).write(to: folder.appending(path: "pid")) }

    /// Once it's working. The old copy isn't needed any more. False if it was already being put back.
    @discardableResult public func settle() -> Bool {
        guard mkdir(folder.appending(path: "decided").path, 0o700) == 0 else { return false }
        discard()
        return true
    }
}
