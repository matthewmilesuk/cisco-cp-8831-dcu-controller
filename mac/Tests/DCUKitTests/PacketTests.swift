import Foundation
import Testing
@testable import DCUKit

let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func pattern() throws -> Bitmap {
    // A PBM file: a short header, then our own layout with black as 1
    var data = try Data(contentsOf: repository.appending(path: "protocol/vectors/pattern.pbm"))
    data = data.suffix(50 * 162)
    return try #require(Bitmap(bytes: data.enumerated().map { ~$1 & ($0 % 50 == 49 ? 0xf0 : 0xff) }))
}

@Test func packetsMatchTheOriginalDriver() throws {
    let expected = try String(contentsOf: repository.appending(path: "protocol/vectors/packets.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
    let picture = try pattern()
    let packets = [Packet.backlight(true), Packet.backlight(false), Packet.contrast(1), Packet.contrast(15), Packet.contrast(30)]
        + (0..<162).map { Packet.row($0, of: picture) }
    #expect(packets.map { $0.map { String(format: "%02x", $0) }.joined() } == expected)
}

@Test func contrastStaysInRange() {
    #expect(Packet.contrast(0) == Packet.contrast(1))
    #expect(Packet.contrast(255) == Packet.contrast(30))
}

@Test func keyCodes() {
    #expect(Key(code: 0x03) == .soft1)
    #expect(Key(code: 0x09) == .ok)
    #expect(Key(code: 0x12) == .soft4)
    #expect(Key(code: 0x16) == .mute)
    #expect(Key(code: 0x17) == nil)
    for key in Key.allCases {
        let event = KeyEvent(KeyEvent.packet(key, down: true))
        #expect(event?.key == key && event?.isDown == true)
    }
    #expect(KeyEvent(Packet.backlight(true)) == nil)
}

@Test func bounceIsDropped() {
    var bounce = Debouncer()
    let start = Date()
    let kept = [(5, 0.0), (5, 0.03), (6, 0.04), (5, 0.05)].map { bounce.accepts($0.0, at: start + $0.1) }
    #expect(kept == [true, false, true, true])
}

@Test func onlyChangesAreSent() throws {
    var look = DialPad.Look()
    #expect(DialPad.changes(from: nil, to: look).count == 3 + 162)
    #expect(DialPad.changes(from: look, to: look).isEmpty)
    let before = look
    look.screen[200, 30] = true
    #expect(DialPad.changes(from: before, to: look) == [Packet.row(30, of: look.screen)])
}

@Test func picturesOfTheScreen() throws {
    let bitmap = try pattern()
    for (lit, scale) in [(true, 1), (true, 4), (false, 2)] {
        let image = bitmap.image(lit: lit, scale: scale), data = try #require(image.dataProvider?.data as Data?)
        #expect(image.width == 396 * scale && image.height == 162 * scale && data.count == image.width * image.height * 4)
        for (x, y) in [(0, 0), (395, 0), (0, 161), (395, 161), (17, 80), (200, 33), (201, 33)] {
            let at = ((y * scale + scale - 1) * image.width + x * scale + scale - 1) * 4, dark = bitmap[x, y]
            #expect(Array(data[at..<at + 4]) == (lit ? (dark ? [8, 22, 74, 255] : [92, 168, 255, 255]) : (dark ? [52, 64, 46, 255] : [142, 158, 120, 255])), "\(x), \(y)")
        }
    }
}
