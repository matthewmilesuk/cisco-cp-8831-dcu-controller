import CoreGraphics
import Foundation

/// What is on the screen: 396 x 162 pixels, each dark or clear
public struct Bitmap: Equatable, Sendable {
    public static let width = 396
    public static let height = 162
    static let rowBytes = 50

    /// Rows from the top, 50 bytes each, left to right, most significant bit first. 1 is dark.
    public private(set) var bytes: [UInt8]

    public init() { bytes = Array(repeating: 0, count: Self.rowBytes * Self.height) }

    /// Raw pixels in the layout above
    public init?(bytes: [UInt8]) {
        guard bytes.count == Self.rowBytes * Self.height else { return nil }
        self.bytes = bytes
    }

    /// Draw with Core Graphics, origin at the top left. Anything darker than mid grey becomes a dark pixel.
    public init(drawing: (CGContext) -> Void) {
        self.init()
        let w = Self.width, h = Self.height
        var grey = [UInt8](repeating: 255, count: w * h)
        grey.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.translateBy(x: 0, y: CGFloat(h))
            context.scaleBy(x: 1, y: -1)
            drawing(context)
        }
        grey.withUnsafeBufferPointer { grey in
            bytes.withUnsafeMutableBufferPointer { bytes in
                for y in 0..<h { for x in 0..<w where grey[y &* w &+ x] < 128 { bytes[y &* Self.rowBytes &+ x >> 3] |= 0x80 >> UInt8(x & 7) } }
            }
        }
    }

    /// Fit a picture to the screen
    public init(image: CGImage) {
        self.init { context in
            let scale = min(CGFloat(Self.width) / CGFloat(image.width), CGFloat(Self.height) / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            context.translateBy(x: 0, y: CGFloat(Self.height))
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: (CGFloat(Self.width) - size.width) / 2, y: (CGFloat(Self.height) - size.height) / 2,
                                           width: size.width, height: size.height))
        }
    }

    public subscript(x: Int, y: Int) -> Bool {
        get { bytes[y * Self.rowBytes + x / 8] & (0x80 >> UInt8(x % 8)) != 0 }
        set {
            let mask = UInt8(0x80) >> UInt8(x % 8)
            if newValue { bytes[y * Self.rowBytes + x / 8] |= mask } else { bytes[y * Self.rowBytes + x / 8] &= ~mask }
        }
    }

    func row(_ y: Int) -> ArraySlice<UInt8> { bytes[y * Self.rowBytes..<(y + 1) * Self.rowBytes] }

    /// A picture of the screen, `scale` times life size
    public func image(lit: Bool, scale: Int = 1) -> CGImage {
        func pixel(_ tone: Design.Tone) -> UInt32 { (tone.light >> 16 | tone.light & 0xff00 | (tone.light & 255) << 16 | 255 << 24).littleEndian }
        let paper = pixel(lit ? Design.padScreen : Design.padScreenOff), ink = pixel(lit ? Design.padInk : Design.padInkOff)
        let w = Self.width * scale
        // Straight into memory, as this is done for every screen that's showing, each time it changes
        let pixels = [UInt32](unsafeUninitializedCapacity: w * Self.height * scale) { out, count in
            count = w * Self.height * scale
            guard let start = out.baseAddress else { return }
            bytes.withUnsafeBufferPointer { bytes in
                var place = start
                for y in 0..<Self.height {
                    let line = place
                    for x in 0..<Self.width {
                        let colour = bytes[y &* Self.rowBytes &+ x >> 3] & (0x80 >> UInt8(x & 7)) != 0 ? ink : paper
                        for _ in 0..<scale { place.initialize(to: colour); place += 1 }
                    }
                    for _ in 1..<max(scale, 1) { place.initialize(from: line, count: w); place += w }
                }
            }
        }
        return CGImage(width: w, height: Self.height * scale, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}
