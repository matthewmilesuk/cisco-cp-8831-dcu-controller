import CoreGraphics
import CoreText
import Foundation

/// What a plugin asks to show. Every part is optional: say what you have, and the app lays it out.
public struct PageContent: Codable, Hashable, Sendable {
    public struct Bar: Codable, Hashable, Sendable {
        public var label: String
        public var value: Double        // 0 to 1
        public var text: String?
        public init(label: String, value: Double, text: String? = nil) { self.label = label; self.value = value; self.text = text }
    }
    public struct Tile: Codable, Hashable, Sendable {
        public enum State: String, Codable, Sendable { case plain, on, ok, bad }
        public var text: String
        public var state: State?
        public var ms: Double?          // how long it took to answer, for the app to show
        public init(text: String, state: State? = nil, ms: Double? = nil) { self.text = text; self.state = state; self.ms = ms }
    }
    /// Keys to ask about before the plugin gets them, with the question for each
    public struct Confirm: Codable, Hashable, Sendable {
        var questions: [String: String]?    // nil: it made no sense, so ask about every key
        public init(_ questions: [String: String]) { self.questions = questions }

        private struct Text: Decodable {
            var text = ""
            init(from decoder: any Decoder) throws { text = (try? decoder.singleValueContainer().decode(String.self)) ?? "" }
        }
        public init(from decoder: any Decoder) throws { questions = (try? decoder.singleValueContainer().decode([String: Text].self))?.mapValues(\.text) }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(questions)
        }

        func question(for key: String) -> String? {
            if let questions, questions[key] == nil { return nil }
            let text = questions?[key]?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
            return text.isEmpty ? "Are you sure?" : text
        }
    }
    private enum CodingKeys: CodingKey { case title, detail, big, lines, bars, tiles, keys, confirm, image }     // all that a plugin can send
    public var title: String?       // top left
    public var detail: String?      // top right
    public var big: String?         // the one thing people look for
    public var lines: [String]?
    public var bars: [Bar]?         // up to 3
    public var tiles: [Tile]?       // up to 9, laid out like the number keys
    public var keys: [String]?      // soft keys 2 to 4. The first is always Back.
    public var confirm: Confirm?
    var isAgenda = false            // for the calendar: a smaller big line, so three more fit
    public var image: String?       // or draw it yourself: 8100 bytes of pixels, base64

    public init(title: String? = nil, detail: String? = nil, big: String? = nil, lines: [String]? = nil,
                bars: [Bar]? = nil, tiles: [Tile]? = nil, keys: [String]? = nil, confirm: Confirm? = nil) {
        self.init(title: title, detail: detail, big: big, lines: lines, bars: bars, tiles: tiles, keys: keys, confirm: confirm, isAgenda: false)
    }

    init(title: String? = nil, detail: String? = nil, big: String? = nil, lines: [String]? = nil, bars: [Bar]? = nil, tiles: [Tile]? = nil,
         keys: [String]? = nil, confirm: Confirm? = nil, isAgenda: Bool) {
        self.isAgenda = isAgenda
        self.confirm = confirm
        self.title = title; self.detail = detail; self.big = big; self.lines = lines
        self.bars = bars; self.tiles = tiles; self.keys = keys
    }
}

/// Draws pages. The rules: labels sit over their keys, tiles copy the number keys,
/// solid black means on or needs you, and nothing is smaller than 16 pixels.
public enum PageRenderer {
    public static func draw(_ page: PageContent, softKeys: [String]) -> Bitmap {
        if let image = page.image, let data = Data(base64Encoded: image), let bitmap = Bitmap(bytes: [UInt8](data)) { return bitmap }
        return Bitmap { context in
            let pen = Pen(context)
            var top: CGFloat = 6
            if page.title != nil || page.detail != nil {
                let detail = pen.text(page.detail ?? "", x: 388, baseline: 20, size: 16, align: .right, width: 180)
                pen.text(page.title ?? "", x: 8, baseline: 20, size: 18, width: 372 - detail)
                pen.line(from: CGPoint(x: 8, y: 27.5), to: CGPoint(x: 388, y: 27.5))
                top = 33
            }
            if let tiles = page.tiles, !tiles.isEmpty {
                pen.tiles(tiles, top: top)
            } else {
                if let big = page.big {
                    let room: CGFloat = page.isAgenda ? 33 : page.lines == nil && page.bars == nil ? 100 : 62
                    let size = pen.fit(big, width: 380, height: room)
                    pen.text(big, x: 8, baseline: top + size * 0.80, size: size)
                    top += size * 0.80 + 14
                }
                for bar in (page.bars ?? []).prefix(3) where top + 26 <= 138 {
                    pen.bar(bar, top: top)
                    top += 34
                }
                for line in page.lines ?? [] where top + 20 <= 138 {
                    pen.text(line, x: 8, baseline: top + 15, size: 17, width: 380)
                    top += 22
                }
            }
            pen.softKeys(softKeys)
        }
    }

    public static func home(time: String, date: String, note: String?, alert: Bool, softKeys: [String]) -> Bitmap {
        Bitmap { context in
            let pen = Pen(context)
            let size = pen.fit(time, width: 372, height: 92)
            pen.text(time, x: 8, baseline: 80, size: size)
            pen.text(date, x: 10, baseline: 122, size: 20, width: note == nil ? 376 : 220)
            if let note {
                let width = min(pen.width(note, size: 16) + 24, 150)
                let box = CGRect(x: 388 - width, y: 101, width: width, height: 30)
                pen.box(box, filled: alert)
                pen.text(note, x: box.midX, baseline: 122, size: 16, align: .centre, width: width - 12, inverted: alert)
            }
            pen.softKeys(softKeys)
        }
    }
}

private struct Pen {
    enum Align { case left, centre, right }
    let context: CGContext

    init(_ context: CGContext) {
        self.context = context
        context.setShouldAntialias(false)
        context.setShouldSmoothFonts(false)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    }

    func font(_ size: CGFloat) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let bold = [kCTFontTraitsAttribute: [kCTFontWeightTrait: size > 30 ? 0.4 : 0.3]] as CFDictionary
        return CTFontCreateCopyWithAttributes(base, size, nil, CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), bold))
    }

    func typeset(_ text: String, size: CGFloat, inverted: Bool = false) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): font(size),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: inverted ? 1 : 0, alpha: 1),
        ]))
    }

    func width(_ text: String, size: CGFloat) -> CGFloat { CTLineGetTypographicBounds(typeset(text, size: size), nil, nil, nil).rounded(.up) }

    /// The largest size that fits
    func fit(_ text: String, width room: CGFloat, height: CGFloat) -> CGFloat {
        let size = min(height, room / max(width(text, size: 100), 1) * 100)
        return max(size.rounded(.down), 16)
    }

    @discardableResult
    func text(_ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, align: Align = .left, width room: CGFloat = .infinity, inverted: Bool = false) -> CGFloat {
        var line = typeset(text, size: size, inverted: inverted)
        if width(text, size: size) > room {
            line = CTLineCreateTruncatedLine(line, room, .end, typeset("…", size: size, inverted: inverted)) ?? line
        }
        let used = CTLineGetTypographicBounds(line, nil, nil, nil)
        let left = switch align { case .left: x; case .centre: x - used / 2; case .right: x - used }
        context.textPosition = CGPoint(x: left.rounded(), y: baseline.rounded())
        CTLineDraw(line, context)
        return used
    }

    func line(from: CGPoint, to: CGPoint) {
        context.setStrokeColor(gray: 0, alpha: 1)
        context.strokeLineSegments(between: [from, to])
    }

    func box(_ rect: CGRect, filled: Bool) {
        let path = CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 4, cornerHeight: 4, transform: nil)
        context.addPath(path)
        context.setFillColor(gray: 0, alpha: 1)
        context.setStrokeColor(gray: 0, alpha: 1)
        if filled { context.fillPath() } else { context.strokePath() }
    }

    func bar(_ bar: PageContent.Bar, top: CGFloat) {
        text(bar.label, x: 8, baseline: top + 18, size: 17, width: 84)
        let frame = CGRect(x: 98, y: top, width: 220, height: 24)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.stroke(frame.insetBy(dx: 0.5, dy: 0.5))
        let value = min(max(bar.value.isFinite ? bar.value : 0, 0), 1)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: frame.minX + 3, y: frame.minY + 3, width: ((frame.width - 6) * value).rounded(), height: frame.height - 6))
        text(bar.text ?? "\(Int((value * 100).rounded()))%", x: 388, baseline: top + 18, size: 17, align: .right, width: 66)
    }

    func tiles(_ tiles: [PageContent.Tile], top: CGFloat) {
        let rows = CGFloat((min(tiles.count, 9) + 2) / 3)
        let height = ((134 - top - (rows - 1) * 4) / rows).rounded(.down)
        for (i, tile) in tiles.prefix(9).enumerated() {
            let box = CGRect(x: 6 + CGFloat(i % 3) * 129, y: top + CGFloat(i / 3) * (height + 4), width: 126, height: height)
            let solid = tile.state == .on || tile.state == .bad
            self.box(box, filled: solid)
            let base = (box.midY + 6).rounded()
            var left = box.minX + 9
            switch tile.state {
            case .ok, .bad:
                mark(bad: tile.state == .bad, at: CGPoint(x: left, y: (box.midY - 5).rounded()), inverted: solid)
                left += 19
            default:
                text("\(i + 1)", x: left, baseline: base + 2, size: 22, inverted: solid)
                left += 23
            }
            text(tile.text, x: left, baseline: base, size: 16, width: box.maxX - left - 5, inverted: solid)
        }
    }

    func mark(bad: Bool, at p: CGPoint, inverted: Bool) {
        context.setStrokeColor(gray: inverted ? 1 : 0, alpha: 1)
        context.setLineWidth(3)
        if bad {
            context.strokeLineSegments(between: [p, CGPoint(x: p.x + 10, y: p.y + 10), CGPoint(x: p.x + 10, y: p.y), CGPoint(x: p.x, y: p.y + 10)])
        } else {
            context.addLines(between: [CGPoint(x: p.x, y: p.y + 6), CGPoint(x: p.x + 4, y: p.y + 10), CGPoint(x: p.x + 12, y: p.y)])
            context.strokePath()
        }
        context.setLineWidth(1)
    }

    func softKeys(_ labels: [String]) {
        guard labels.contains(where: { !$0.isEmpty }) else { return }
        line(from: CGPoint(x: 0, y: 138.5), to: CGPoint(x: 396, y: 138.5))
        for (i, label) in labels.prefix(4).enumerated() {
            let left = CGFloat(i) * 99
            if i > 0 { line(from: CGPoint(x: left + 0.5, y: 138), to: CGPoint(x: left + 0.5, y: 162)) }
            text(label, x: left + 50, baseline: 156, size: 16, align: .centre, width: 93)
        }
    }
}
