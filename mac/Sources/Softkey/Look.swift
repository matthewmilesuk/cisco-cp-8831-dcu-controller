import AppKit
import DCUKit
import SwiftUI

/// The look: a plain page, thin lines, small type, and colour only where it means something.
/// The values are in Design.swift. These are the parts made from them.
extension Color {
    /// With Increase Contrast on, lines and quiet words move up to the next stronger one
    init(_ tone: Design.Tone) {
        let strong = [Design.line: Design.line3, Design.line2: Design.text3, Design.line3: Design.text3, Design.grid: Design.line3, Design.text3: Design.text2, Design.text2: Design.text1][tone] ?? tone
        self.init(nsColor: NSColor(name: nil) { appearance in
            let kind = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) ?? .aqua
            let hex = switch kind {
            case .darkAqua: tone.dark
            case .accessibilityHighContrastDarkAqua: strong.dark
            case .accessibilityHighContrastAqua: strong.light
            default: tone.light
            }
            return NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
}
extension ShapeStyle where Self == Color { static func tone(_ tone: Design.Tone) -> Color { Color(tone) } }

extension Font {
    static let title = Font.system(size: 15, weight: .semibold)
    static let heading = Font.system(size: 13, weight: .semibold)
    static let body13 = Font.system(size: 13)
    static let label = Font.system(size: 11)
    static let code = Font.system(size: 13, design: .monospaced)
}

extension View {
    /// Everything in a window starts from this
    func softkeyLook() -> some View { font(.body13).monospacedDigit().foregroundStyle(.tone(Design.text2)).tint(Color(Design.blueText)) }

    /// A card is the colour of the page, with a thin line round it
    func card(padding: CGFloat = Design.gap3, line: Bool = true) -> some View {
        self.padding(padding).background(Color(Design.bg), in: .rect(cornerRadius: Design.corner))
            .overlay { if line { RoundedRectangle(cornerRadius: Design.corner).strokeBorder(Color(Design.line)) } }
    }

    func inputBox(focused: Bool) -> some View { modifier(InputBox(focused: focused)) }
}

/// A soft box to type in: a grey line under the pointer, a blue one while typing
private struct InputBox: ViewModifier {
    let focused: Bool
    @Local private var isOver = false
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).foregroundStyle(.tone(Design.text1)).padding(.horizontal, Design.gap2).padding(.vertical, 6).frame(minHeight: Design.control)
            .background(Color(Design.soft), in: .rect(cornerRadius: Design.corner))
            .overlay(RoundedRectangle(cornerRadius: Design.corner).strokeBorder(focused ? Color(Design.blueText) : isOver ? Color(Design.line2) : .clear, lineWidth: focused ? 2 : 1))
            .onHover { isOver = $0 }
    }
}

/// Ink for a row in a list. On the Mac's own strong highlight every word turns white.
struct RowInk: ViewModifier {
    let tone: Design.Tone
    @Environment(\.backgroundProminence) private var ground
    func body(content: Content) -> some View { content.foregroundStyle(.tone(ground == .increased ? Design.onSolid : tone)) }
}
extension View { func rowInk(_ tone: Design.Tone) -> some View { modifier(RowInk(tone: tone)) } }

struct Hairline: View { var body: some View { Rectangle().fill(Color(Design.line)).frame(height: 1).accessibilityHidden(true) } }

/// A form as a column of cards. In a side panel the ground is tinted and the cards have no line.
struct CardForm: FormStyle {
    var isSide = false
    var scrolls = true
    func makeBody(configuration: Configuration) -> some View {
        let cards = VStack(spacing: Design.gap2) {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: Design.gap2) {
                    if !section.header.isEmpty { section.header.font(.heading).foregroundStyle(.tone(Design.text1)).accessibilityAddTraits(.isHeader) }
                    ForEach(subviews: section.content) { row in row.frame(maxWidth: .infinity, alignment: .leading) }
                    if !section.footer.isEmpty { section.footer.font(.label).foregroundStyle(.tone(Design.text3)).fixedSize(horizontal: false, vertical: true) }
                }.card(padding: isSide ? Design.gap4 : Design.gap3, line: !isSide)
            }
        }
        .padding(Design.gap3)
        .labeledContentStyle(Fact()).toggleStyle(RowSwitch()).buttonStyle(Plain()).softkeyLook()
        let ground = Color(isSide ? Design.panel : Design.bg)
        if scrolls { ScrollView { cards }.background(ground) } else { cards.background(ground) }
    }
}

/// The name on the left, the value on the right
struct Fact: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.gap3) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(.tone(Design.text3)).multilineTextAlignment(.trailing)
        }.frame(minHeight: 20)
    }
}

struct RowSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Design.gap3) {
            configuration.label.accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(Color(Design.blue))
        }
    }
}

/// A pop-up menu with its name on the left
struct Choice<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    var isLong = false      // some of the choices may not fit
    @ViewBuilder var options: Options
    init(_ title: String, selection: Binding<Value>, isLong: Bool = false, @ViewBuilder options: () -> Options) { self.title = title; _selection = selection; self.isLong = isLong; self.options = options() }
    var body: some View {
        let picker = Picker(title, selection: $selection) { options }.labelsHidden().tint(Color(Design.text1))
        HStack(spacing: Design.gap3) {
            Text(title).fixedSize().layoutPriority(1).accessibilityHidden(true)
            Spacer(minLength: 0)
            if isLong { ViewThatFits(in: .horizontal) { picker.fixedSize(); picker } } else { picker.fixedSize() }
        }
    }
}

// Buttons. One solid one in a window at most.

private struct ButtonFace: View {
    let label: ButtonStyleConfiguration.Label
    var words: Design.Tone, line: Design.Tone? = nil, ground: Design.Tone? = nil, over: Design.Tone
    var isWide = false, isPressed = false
    @Environment(\.isEnabled) private var isEnabled
    @Local private var isOver = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Design.corner), fill = isOver || isPressed ? over : ground
        label.font(.body13).lineLimit(1).foregroundStyle(.tone(words)).padding(.horizontal, isWide ? Design.gap2 : Design.gap3).frame(maxWidth: isWide ? .infinity : nil).frame(height: Design.control)
            .background(fill.map { Color($0) } ?? .clear, in: shape)
            .overlay { if let line { shape.strokeBorder(Color(line)) } }
            .contentShape(shape).contentShape(.focusEffect, shape).opacity(isEnabled ? 1 : 0.45).onHover { isOver = $0 }
    }
}

/// Everything ordinary, or red for one that takes something away
struct Plain: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isBad = configuration.role == .destructive
        ButtonFace(label: configuration.label, words: isBad ? Design.badText : Design.text2, line: isBad ? Design.badText : Design.line2, over: isBad ? Design.badTint : Design.soft, isPressed: configuration.isPressed)
    }
}
/// A good thing to do, the width of its column
struct Outlined: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ButtonFace(label: configuration.label, words: Design.blueText, line: Design.blueText, over: Design.blueTint, isWide: true, isPressed: configuration.isPressed) }
}
/// The one thing a window is for
struct Main: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ButtonFace(label: configuration.label, words: Design.onSolid, ground: Design.blue, over: Design.bluePress, isPressed: configuration.isPressed) }
}

struct LinkButton: View {
    let title: String, action: () -> Void
    @Local private var isOver = false
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(action: action) { Text(title).underline(isOver).foregroundStyle(.tone(Design.blueText)).contentShape(.rect) }.buttonStyle(.plain).onHover { isOver = $0 } }
}

/// How something is. The ring says it by sight, and there are always words beside it.
enum Ring {
    case good, warn, bad, off
    var tone: Design.Tone { switch self { case .good: Design.goodStrip; case .warn: Design.warnFill; case .bad: Design.badFill; case .off: Design.line2 } }
}

/// A line picture in a square
struct Face: View {
    let symbol: String
    var ring = Ring.off
    var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .light)).foregroundStyle(.tone(Design.text3)).frame(width: 40, height: 40)
            .overlay(RoundedRectangle(cornerRadius: Design.cornerLarge).strokeBorder(Color(ring.tone), lineWidth: ring == .off ? 1 : 2)).accessibilityHidden(true)
    }
}

/// For the handful of things people look for by sight
struct TileButton: View {
    let name: String, detail: String, symbol: String
    var ring = Ring.off
    var width: CGFloat = 84
    let action: () -> Void
    @Local private var isOver = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Face(symbol: symbol, ring: ring)
                VStack(spacing: 0) {
                    Text(name).foregroundStyle(.tone(Design.text2)).lineLimit(2)
                    Text(detail).foregroundStyle(.tone(Design.text3)).lineLimit(2)
                }.font(.label).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.frame(width: width, alignment: .top).padding(.vertical, Design.gap1).background(isOver ? Color(Design.faint) : .clear, in: .rect(cornerRadius: Design.corner)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { isOver = $0 }.help("\(name): \(detail)").accessibilityElement(children: .combine)
    }
}

struct CardHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) { self.title = title; self.trailing = trailing() }
    var body: some View {
        HStack(spacing: Design.gap2) { Text(title).font(.heading).foregroundStyle(.tone(Design.text1)).accessibilityAddTraits(.isHeader); Spacer(minLength: 0); trailing }.frame(minHeight: 20)
    }
}

/// One sentence worth noticing. Only the picture is coloured.
struct Note: View {
    let text: String
    var isBad = false
    var body: some View {
        HStack(alignment: .top, spacing: Design.gap2) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.tone(isBad ? Design.badFill : Design.warnFill)).frame(width: 20, height: 20).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.padding(Design.gap2).frame(maxWidth: .infinity, alignment: .leading).background(Color(Design.soft), in: .rect(cornerRadius: Design.corner))
    }
}

/// Nothing here yet: what is missing, and what to do about it
struct Missing<Action: View>: View {
    let title: String, text: String
    @ViewBuilder var action: Action
    init(_ title: String, _ text: String, @ViewBuilder action: () -> Action = { EmptyView() }) { self.title = title; self.text = text; self.action = action() }
    var body: some View {
        VStack(alignment: .leading, spacing: Design.gap2) {
            VStack(alignment: .leading, spacing: 0) { Text(title).font(.heading).foregroundStyle(.tone(Design.text1)); Text(text).fixedSize(horizontal: false, vertical: true) }
            action
        }.frame(maxWidth: 420, alignment: .leading)
    }
}
