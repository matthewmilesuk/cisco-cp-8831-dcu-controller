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
        for y in 0..<h { for x in 0..<w where grey[y * w + x] < 128 { self[x, y] = true } }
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
        let paper: [UInt8] = lit ? [92, 168, 255, 255] : [142, 158, 120, 255]
        let ink: [UInt8] = lit ? [8, 22, 74, 255] : [52, 64, 46, 255]
        let w = Self.width * scale
        var pixels = [UInt8]()
        pixels.reserveCapacity(w * Self.height * scale * 4)
        for y in 0..<Self.height {
            var line = [UInt8]()
            line.reserveCapacity(w * 4)
            for x in 0..<Self.width { for _ in 0..<scale { line += self[x, y] ? ink : paper } }
            for _ in 0..<scale { pixels += line }
        }
        return CGImage(width: w, height: Self.height * scale, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}
