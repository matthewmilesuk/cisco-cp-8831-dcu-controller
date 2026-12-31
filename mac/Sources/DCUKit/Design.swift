/// Every colour and size the app uses, and the only place they are written down.
///
/// They are the values in esp32/web/design.css, under the same names without the `--bm-`.
/// DesignTests reads that file and fails if the two differ.
public enum Design {
    public struct Tone: Sendable, Hashable {
        public let name: String, light: UInt32, dark: UInt32
        init(_ name: String, _ light: UInt32, _ dark: UInt32) { self.name = name; self.light = light; self.dark = dark }
    }

    // Words
    public static let text1 = Tone("text-1", 0x212327, 0xf9fafa), text2 = Tone("text-2", 0x50565e, 0xdee0e3), text3 = Tone("text-3", 0x676f79, 0xb7bcc2)
    public static let onSolid = Tone("on-solid", 0xffffff, 0xffffff)
    // Ground and lines
    public static let bg = Tone("bg", 0xffffff, 0x131416), soft = Tone("soft", 0xf4f5f6, 0x1f2124), faint = Tone("faint", 0xf9fafa, 0x1c1e21), panel = Tone("panel", 0xf9fafa, 0x1c1e21)
    public static let line = Tone("line", 0xeeeff1, 0x26282b), line2 = Tone("line-2", 0xdee0e3, 0x42474d), line3 = Tone("line-3", 0xc2c6cb, 0x50565e)
    // Blue: press me, or chosen
    public static let blue = Tone("blue", 0x0066ee, 0x0e69d8), bluePress = Tone("blue-press", 0x0049a8, 0x0b54ad), blueText = Tone("blue-text", 0x0066ee, 0x4797ff)
    public static let blueTint = Tone("blue-tint", 0xe5f1ff, 0x05254d), blueTint2 = Tone("blue-tint-2", 0xcce2ff, 0x1b2f4a)
    // State
    public static let goodStrip = Tone("good-strip", 0x61d682, 0x2fa252), goodText = Tone("good-text", 0x20773a, 0x37be5f)
    public static let warnFill = Tone("warn-fill", 0xf5a524, 0xe79913), warnStrip = Tone("warn-strip", 0xffdd1a, 0xdfbd16), warnText = Tone("warn-text", 0x8a5a10, 0xf0b042)
    public static let badFill = Tone("bad-fill", 0xf0383b, 0xee6368), badText = Tone("bad-text", 0xc12f34, 0xf27d81), badTint = Tone("bad-tint", 0xfdeced, 0x3e1416)
    // Graphs
    public static let incoming = Tone("in", 0x0a9bd0, 0x63bde3), incomingArea = Tone("in-area", 0x44c6fd, 0x3da8d6), incomingText = Tone("in-text", 0x26708f, 0x80c7e5)
    public static let outgoing = Tone("out", 0xa354e3, 0xb47cde), outgoingText = Tone("out-text", 0x8342b8, 0xc29fdf)
    public static let c1 = Tone("c1", 0x0066ee, 0x3f8ef5), c2 = Tone("c2", 0xd97500, 0xd98200)
    public static let grid = Tone("grid", 0xeef0f1, 0x2b2e32), axis = Tone("axis", 0x676f79, 0xb7bcc2)
    public static let tip = Tone("tip", 0x2b2d31, 0x34383d), tipText = Tone("tip-text", 0xffffff, 0xf9fafa), tipText2 = Tone("tip-text-2", 0xc2c6cb, 0xcbced2)

    public static let tones = [text1, text2, text3, onSolid, bg, soft, faint, panel, line, line2, line3, blue, bluePress, blueText, blueTint, blueTint2, goodStrip, goodText,
                               warnFill, warnStrip, warnText, badFill, badText, badTint, incoming, incomingArea, incomingText, outgoing, outgoingText, c1, c2, grid, axis, tip, tipText, tipText2]

    // Sizes
    public static let corner = 4.0, cornerLarge = 8.0
    public static let gap1 = 4.0, gap2 = 8.0, gap3 = 12.0, gap4 = 16.0, gap5 = 24.0
    public static let side = 280.0, sidePanel = 400.0, control = 32.0, row = 33.0, rowTight = 24.0
    public static let sizes = ["r": corner, "r-lg": cornerLarge, "1": gap1, "2": gap2, "3": gap3, "4": gap4, "5": gap5, "side-w": side, "panel-w": sidePanel, "ctl": control, "row": row, "row-tight": rowTight]

    // The drawing of the dial pad has a few colours of its own. The website calls them --sk-.
    public static let padCase = Tone("case", 0x33363b, 0x2c2f33), padTop = Tone("top", 0x1a1c1f, 0x0b0c0d), padKey = Tone("key", 0x4a4e55, 0x43474d), padMark = Tone("mark", 0xf9fafa, 0xf9fafa)
    public static let padScreen = Tone("screen", 0x5ca8ff, 0x5ca8ff), padInk = Tone("ink", 0x07153d, 0x07153d)
    /// With the backlight off
    public static let padScreenOff = Tone("screen-off", 0x8e9e78, 0x8e9e78), padInkOff = Tone("ink-off", 0x34402e, 0x34402e)
}
