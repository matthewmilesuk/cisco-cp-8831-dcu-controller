import Foundation

/// The bytes that go over USB, as described in protocol/payload_description.md
public enum Packet {
    public static let size = 64
    public static let contrastRange = 1...30

    static func make(_ command: UInt8, _ payload: [UInt8]) -> Data {
        var data = Data([command, 0, UInt8(size), 0] + payload)
        data.append(Data(count: size - data.count))
        return data
    }

    public static func row(_ y: Int, of bitmap: Bitmap) -> Data {
        // The device draws from right to left
        var mirrored = [UInt8](repeating: 0, count: Bitmap.rowBytes)
        for x in 0..<Bitmap.width where bitmap[x, y] {
            let place = Bitmap.width - 1 - x
            mirrored[place / 8] |= 0x80 >> UInt8(place % 8)
        }
        return make(0x42, [0, 0, UInt8(y), 0, 0x8c, 0x01] + mirrored)
    }

    public static func backlight(_ on: Bool) -> Data { make(0x4a, [on ? 1 : 0, 0]) }

    public static func contrast(_ level: Int) -> Data {
        make(0x4c, [UInt8(min(max(level, contrastRange.lowerBound), contrastRange.upperBound)), 0])
    }

    public static func light(_ light: Light) -> Data { make(0x50, light.bytes + [0]) }

    /// In words, for the traffic list
    public static func describe(_ data: Data) -> String {
        let b = [UInt8](data)
        guard b.count >= 7 else { return "Unknown" }
        switch b[0] {
        case 0x42: return "Screen row \(b[6])"
        case 0x4a: return b[4] == 0 ? "Backlight off" : "Backlight on"
        case 0x4c: return "Contrast \(b[4])"
        case 0x50: return b[4...6].allSatisfy { $0 == 0 } ? "Lights off" : "Lights"
        case 0x30: return "\(KeyEvent(data)?.name ?? "Key") \(b[6] == 1 ? "pressed" : "released")"
        default: return "Unknown"
        }
    }
}

/// The colour bytes for the button lights, in the order they are sent.
///
/// The notes say red comes first. Mark's driver sends it last. A real unit will settle it.
public struct Light: Equatable, Hashable, Sendable {
    public var bytes: [UInt8]
    public init(_ first: UInt8, _ second: UInt8, _ third: UInt8) { bytes = [first, second, third] }
    public static let off = Light(0, 0, 0)
    public static let first = Light(255, 0, 0)
    public static let second = Light(0, 255, 0)
    public static let third = Light(0, 0, 255)
    /// Lights the mute key, which can only be red, whichever byte turns out to be red
    public static let mute = Light(255, 0, 255)
    public var lightsMuteKey: Bool { bytes[0] > 0 || bytes[2] > 0 }
}

public enum Key: String, CaseIterable, Sendable, Codable {
    case one = "1", two = "2", three = "3", soft1, up
    case four = "4", five = "5", six = "6", soft2, ok
    case seven = "7", eight = "8", nine = "9", soft3, down
    case star = "*", zero = "0", hash = "#", soft4
    case call, volumeUp, volumeDown, mute

    /// The cases above are in the order of the codes the device sends
    public var code: UInt8 { UInt8(Self.allCases.firstIndex(of: self)!) }
    public init?(code: UInt8) {
        guard Int(code) < Self.allCases.count else { return nil }
        self = Self.allCases[Int(code)]
    }
    public var digit: Int? { Int(rawValue) }
    public var softIndex: Int? { [.soft1, .soft2, .soft3, .soft4].firstIndex(of: self) }
    public var name: String {
        switch self {
        case .soft1, .soft2, .soft3, .soft4: "Soft key \(softIndex! + 1)"
        case .up: "Up"
        case .down: "Down"
        case .ok: "Centre"
        case .call: "Call"
        case .mute: "Mute"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        default: rawValue
        }
    }
}

public struct KeyEvent: Equatable, Sendable {
    public let code: UInt8
    public let isDown: Bool
    public var key: Key? { Key(code: code) }
    public var name: String { key?.name ?? String(format: "Key 0x%02x", code) }

    public init?(_ packet: Data) {
        let b = [UInt8](packet)
        guard b.count >= 7, b[0] == 0x30, b[6] <= 1 else { return nil }
        code = b[4]
        isDown = b[6] == 1
    }

    public static func packet(_ key: Key, down: Bool) -> Data {
        Data([0x30, 0, 8, 0, key.code, 0, down ? 1 : 0, 0]) + Data(count: Packet.size - 8)
    }
}
