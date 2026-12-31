import Foundation

public struct DeviceInfo: Equatable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var name: String
    public var maker: String
    public var speed: String
    public var usbID: String { String(format: "%04x:%04x", vendorID, productID) }
}

/// A dial pad we can talk to: a real one over USB, or a pretend one
public protocol Connection: AnyObject, Sendable {
    var info: DeviceInfo { get }
    var isSimulated: Bool { get }
    /// Begin listening. Neither closure is called on the main thread. `onClose` is called once, unless `close()` was.
    func start(onPacket: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String) -> Void)
    /// Send in order, then report if all of them went
    func send(_ packets: [Data], done: @escaping @Sendable (Bool) -> Void)
    func close()
}

/// Works out what a real unit would be showing, by decoding the packets on its own
public final class SimulatedDCU: Connection, @unchecked Sendable {
    public let info = DeviceInfo(vendorID: 0x1cbe, productID: 0x0009, name: "Pretend dial pad", maker: "Softkey", speed: "None")
    public let isSimulated = true

    private let queue = DispatchQueue(label: "dcu.simulated")
    private var onPacket: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String) -> Void)?
    private var state = State()

    public struct State: Equatable, Sendable {
        public var glass = Bitmap()
        public var backlight = false
        public var contrast: Int?
        public var light = Light.off
        public var rowsReceived = 0
        public var problems: [String] = []
    }

    public init() {}

    public var current: State { queue.sync { state } }

    public func start(onPacket: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String) -> Void) {
        queue.sync { self.onPacket = onPacket; self.onClose = onClose }
    }

    public func send(_ packets: [Data], done: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard onPacket != nil else { return done(false) }
            packets.forEach(receive)
            done(true)
        }
    }

    public func close() { queue.sync { onPacket = nil; onClose = nil } }

    public func press(_ key: Key) {
        queue.async { [self] in
            onPacket?(KeyEvent.packet(key, down: true))
            onPacket?(KeyEvent.packet(key, down: false))
        }
    }

    public func unplug() {
        queue.async { [self] in
            let tell = onClose
            onPacket = nil; onClose = nil
            tell?("The cable was pulled out")
        }
    }

    private func receive(_ data: Data) {
        let b = [UInt8](data)
        guard b.count == 64, b[1] == 0, b[2] == 64, b[3] == 0 else { return state.problems.append("Bad header") }
        switch b[0] {
        case 0x42:
            guard b[6] < 162, b[7] == 0, b[8] == 0x8c, b[9] == 1 else { return state.problems.append("Bad row") }
            for i in 0..<396 { state.glass[395 - i, Int(b[6])] = (b[10 + i / 8] >> (7 - UInt8(i % 8))) & 1 == 1 }
            state.rowsReceived += 1
        case 0x4a: state.backlight = b[4] != 0
        case 0x4c:
            guard (1...30).contains(b[4]) else { return state.problems.append("Bad contrast") }
            state.contrast = Int(b[4])
        case 0x50: state.light = Light(b[4], b[5], b[6])
        default: state.problems.append("Unknown command")
        }
    }
}
