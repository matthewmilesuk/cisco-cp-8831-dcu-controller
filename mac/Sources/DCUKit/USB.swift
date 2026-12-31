import Foundation
import IOKit
import IOKit.usb
import IOUSBHost

public struct PlainError: LocalizedError {
    public let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Finding USB devices. None of this needs admin rights or a driver.
public enum USB {
    /// The V01 unit. Later versions may differ, so the app can remember others.
    public static let knownID = (vendor: 0x1cbe, product: 0x0009)

    /// Every USB device plugged in
    public static func devices() -> [DeviceInfo] {
        services(of: "IOUSBHostDevice").map { service in
            defer { IOObjectRelease(service) }
            return info(service)
        }
    }

    static func services(of kind: String) -> [io_service_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [io_service_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 { found.append(service) }
        return found
    }

    static func property<T>(_ service: io_service_t, _ key: String, _ type: T.Type) -> T? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? T
    }

    static func info(_ device: io_service_t) -> DeviceInfo {
        let speeds = [0: "Unknown", 1: "12 Mbps", 2: "1.5 Mbps", 3: "480 Mbps", 4: "5 Gbps", 5: "10 Gbps", 6: "20 Gbps"]
        return DeviceInfo(vendorID: property(device, "idVendor", Int.self) ?? 0, productID: property(device, "idProduct", Int.self) ?? 0,
                          name: property(device, "USB Product Name", String.self) ?? "Unnamed",
                          maker: property(device, "USB Vendor Name", String.self) ?? "Unknown",
                          speed: speeds[property(device, "Device Speed", Int.self) ?? 0] ?? "Unknown")
    }

    /// Open the first device with one of these IDs. Returns nil if none is plugged in.
    public static func open(ids: [(vendor: Int, product: Int)]) throws -> USBConnection? {
        for interface in services(of: "IOUSBHostInterface") {
            defer { IOObjectRelease(interface) }
            guard property(interface, "bInterfaceNumber", Int.self) == 0,
                  let vendor = property(interface, "idVendor", Int.self), let product = property(interface, "idProduct", Int.self),
                  ids.contains(where: { $0.vendor == vendor && $0.product == product }) else { continue }
            var device: io_service_t = 0
            IORegistryEntryGetParentEntry(interface, kIOServicePlane, &device)
            defer { if device != 0 { IOObjectRelease(device) } }
            return try USBConnection(interface: interface, info: info(device))
        }
        return nil
    }
}

/// Calls back on the main thread when anything is plugged in or pulled out
public final class USBWatcher {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators: [io_iterator_t] = []
    private let onChange: () -> Void

    public init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for (event, kind) in [(kIOMatchedNotification, "IOUSBHostInterface"), (kIOTerminatedNotification, "IOUSBHostDevice")] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, event, IOServiceMatching(kind), { me, iterator in
                USBWatcher.drain(iterator)
                Unmanaged<USBWatcher>.fromOpaque(me!).takeUnretainedValue().onChange()
            }, me, &iterator)
            USBWatcher.drain(iterator)      // also arms the notification
            iterators.append(iterator)
        }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }
}

/// A real dial pad
public final class USBConnection: Connection, @unchecked Sendable {
    public let info: DeviceInfo
    public let isSimulated = false

    private let queue = DispatchQueue(label: "dcu.usb")             // completions
    private let writing = DispatchQueue(label: "dcu.usb.writing")   // blocks while sending
    private let interface: IOUSBHostInterface
    private let input: IOUSBHostPipe
    private let output: IOUSBHostPipe
    private let buffer = NSMutableData(length: Packet.size)!
    private var onPacket: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String) -> Void)?
    private var closed = false

    init(interface service: io_service_t, info: DeviceInfo) throws {
        self.info = info
        do {
            interface = try IOUSBHostInterface(__ioService: service, options: [], queue: queue, interestHandler: nil)
        } catch {
            throw PlainError("macOS would not hand over the dial pad. Another app may be using it. (\(error.localizedDescription))")
        }
        do {
            input = try interface.copyPipe(withAddress: 0x81)
            output = try interface.copyPipe(withAddress: 0x01)
        } catch {
            interface.destroy()
            throw PlainError("This device does not have the connections a dial pad has.")
        }
    }

    public func start(onPacket: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String) -> Void) {
        queue.async { [self] in
            self.onPacket = onPacket
            self.onClose = onClose
            listen()
        }
    }

    private func listen() {
        guard !closed else { return }
        do {
            try input.enqueueIORequest(with: buffer, completionTimeout: 0) { [weak self] status, count in
                guard let self, !self.closed else { return }
                guard status == kIOReturnSuccess else { return self.lost("USB error \(String(UInt32(bitPattern: status), radix: 16))") }
                self.onPacket?(Data(self.buffer as Data).prefix(count))
                self.listen()
            }
        } catch { lost(error.localizedDescription) }
    }

    public func send(_ packets: [Data], done: @escaping @Sendable (Bool) -> Void) {
        writing.async { [self] in
            // An interrupt pipe does not accept a timeout
            let interrupt = output.descriptors.pointee.descriptor.bmAttributes & 3 == 3
            for packet in packets {
                do {
                    try output.__sendIORequest(with: NSMutableData(data: packet), bytesTransferred: nil, completionTimeout: interrupt ? 0 : 1)
                } catch {
                    queue.async { self.lost(error.localizedDescription) }
                    return done(false)
                }
            }
            done(true)
        }
    }

    private func lost(_ reason: String) {
        guard !closed else { return }
        let tell = onClose
        shut()
        tell?(reason)
    }

    public func close() { queue.async { self.shut() } }

    private func shut() {
        guard !closed else { return }
        closed = true
        onPacket = nil
        onClose = nil
        interface.destroy()
    }
}
