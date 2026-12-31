// Makes the signed list of updates that goes with each release. It needs a Mac, and nothing installed but the Command Line Tools.
//
//   swift tools/updates.swift key PRIVATE_KEY_FILE
//       Makes a new key, once, and prints the public half to build into each version.
//   swift tools/updates.swift sign PRIVATE_KEY_FILE RELEASE_FOLDER
//       RELEASE_FOLDER has the files and a release.json that says what they are:
//         { "mac": { "version": "0.6.0", "file": "Softkey-0.6.0.dmg", "needs": "26.0", "notes": "What's new" },
//           "linux": { "version": "0.4.0", "file": "softkey_0.4.0_all.deb", "notes": "What's new" } }
//       It adds softkey-updates.json and softkey-updates.json.sig. Put those two and the files on the release.
//
// Keep the private key out of this repository, and backed up. Anyone who has it can put anything on
// everyone's machines. If it's lost, nobody can be updated.
import CryptoKit
import Foundation

func stop(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

let arguments: [String] = Array(CommandLine.arguments.dropFirst()), files = FileManager.default
guard arguments.count >= 2 else { stop("Use: updates.swift key FILE, or updates.swift sign FILE FOLDER") }
let keyFile = URL(filePath: arguments[1]).standardizedFileURL.resolvingSymlinksInPath()

var above = keyFile.deletingLastPathComponent()
while above.path != "/" {
    if files.fileExists(atPath: above.appending(path: ".git").path) { stop("The private key must not be kept inside a git repository.") }
    above.deleteLastPathComponent()
}

switch arguments[0] {
case "key":
    let key = Curve25519.Signing.PrivateKey()
    // Never over one that is there, and only readable by you
    let place = open(keyFile.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard place >= 0 else { stop("Could not make \(keyFile.path): \(String(cString: strerror(errno)))") }
    FileHandle(fileDescriptor: place, closeOnDealloc: true).write(Data((key.rawRepresentation.base64EncodedString() + "\n").utf8))
    print(key.publicKey.rawRepresentation.base64EncodedString())

case "sign":
    guard arguments.count == 3 else { stop("Use: updates.swift sign FILE FOLDER") }
    let folder = URL(filePath: arguments[2])
    let mode = (try? files.attributesOfItem(atPath: keyFile.path))?[.posixPermissions] as? Int ?? 0
    guard mode & 0o077 == 0 else { stop("Other people can read the private key. Run: chmod 600 on it") }
    guard let text = try? String(contentsOf: keyFile, encoding: .utf8), let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { stop("That isn't a private key.") }
    guard let given = try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "release.json"))) as? [String: [String: String]], !given.isEmpty else { stop("release.json is missing, or not right.") }
    var platforms: [String: Any] = [:]
    for (name, one) in given {
        guard Set(one.keys).isSubset(of: ["version", "file", "needs", "notes"]), let version = one["version"], version.wholeMatch(of: #/[0-9]{1,6}(\.[0-9]{1,6}){1,3}/#) != nil,
              let file = one["file"], file.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._-]*/#) != nil else { stop("\(name) in release.json isn't right.") }
        guard let data = try? Data(contentsOf: folder.appending(path: file)), !data.isEmpty else { stop("\(file) is missing.") }
        var entry: [String: Any] = one
        entry["size"] = data.count
        entry["sha256"] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        platforms[name] = entry
    }
    let list = try! JSONSerialization.data(withJSONObject: ["format": 1, "platforms": platforms], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    let signature = try! key.signature(for: list)
    guard key.publicKey.isValidSignature(signature, for: list) else { stop("The signature didn't check out.") }
    do {
        try list.write(to: folder.appending(path: "softkey-updates.json"))
        try Data((signature.base64EncodedString() + "\n").utf8).write(to: folder.appending(path: "softkey-updates.json.sig"))
    } catch { stop(error.localizedDescription) }
    print("Signed \(platforms.keys.sorted().joined(separator: ", ")). The public key is \(key.publicKey.rawRepresentation.base64EncodedString())")

default: stop("Use: updates.swift key FILE, or updates.swift sign FILE FOLDER")
}
