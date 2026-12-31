import AppKit
import SwiftUI

/// The look, shared with the other versions: flat panels split by hairlines, one blue, and live lines in cyan and purple
enum Look {
    static let page = colour(0xffffff, 0x131518)
    static let bar = colour(0xf3f4f6, 0x1e2126)         // chips, inputs, bars
    static let line = colour(0xe3e6ea, 0x2b2f36, strongLight: 0x8a919b, strongDark: 0x7d8590)
    static let ring = colour(0xd5dae0, 0x3b414a, strongLight: 0x6b727c, strongDark: 0x9aa2ad)
    static let text = colour(0x212327, 0xe8eaed)
    static let quiet = colour(0x5a626d, 0xa3abb6, strongLight: 0x3b424c, strongDark: 0xc9cfd7)
    static let accent = colour(0x0062e0, 0x4d9fff)
    static let filled = colour(0x0062e0, 0x1f6fd6)      // behind white text
    static let cyan = colour(0x00b8e6, 0x22c5f0)
    static let cyanText = colour(0x00799c, 0x22c5f0)
    static let purple = colour(0x8b2fc9, 0xc07bf2)
    static let amber = colour(0xe0a800, 0xf2c200)
    static let amberText = colour(0x8a6100, 0xf2c200)
    static let good = colour(0x2ab566, 0x2ab566)
    static let goodText = colour(0x14803f, 0x4fd68a)
    static let bad = colour(0xe5383b, 0xe5383b)
    static let badText = colour(0xc4262a, 0xff7b7f)

    /// The strong ones are for Increase Contrast
    private static func colour(_ light: UInt32, _ dark: UInt32, strongLight: UInt32? = nil, strongDark: UInt32? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let kind = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) ?? .aqua
            let hex = switch kind {
            case .darkAqua: dark
            case .accessibilityHighContrastDarkAqua: strongDark ?? dark
            case .accessibilityHighContrastAqua: strongLight ?? light
            default: light
            }
            return NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
}

extension Font {
    static let heading = Font.system(size: 14, weight: .semibold)
    static let small = Font.system(size: 12)
}

extension View {
    /// A flat panel with a hairline round it
    func panel(_ padding: CGFloat = 14) -> some View {
        self.padding(padding).background(Look.page, in: .rect(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line))
    }

    /// A box to type in
    func inputBox(focused: Bool) -> some View {
        textFieldStyle(.plain).padding(.horizontal, 8).padding(.vertical, 5).background(Look.bar, in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(focused ? Look.accent : Look.line, lineWidth: focused ? 2 : 1))
    }

    /// Everything in a window starts from this
    func softkeyLook() -> some View { font(.system(size: 13)).foregroundStyle(Look.text).tint(Look.accent) }
}

struct Hairline: View { var body: some View { Rectangle().fill(Look.line).frame(height: 1).accessibilityHidden(true) } }

/// A form as a column of panels, instead of the system's rounded groups
struct PanelForm: FormStyle {
    var scrolls = true
    func makeBody(configuration: Configuration) -> some View {
        let panels = VStack(spacing: 10) {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if !section.header.isEmpty { section.header.font(.heading).padding(.bottom, 7).accessibilityAddTraits(.isHeader) }
                    Group(subviews: section.content) { rows in
                        ForEach(rows.indices, id: \.self) { i in
                            if i > 0 { Hairline() }
                            rows[i].frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7)
                        }
                    }
                    if !section.footer.isEmpty { section.footer.font(.small).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 5) }
                }.panel()
            }
        }
        .padding(12)
        .labeledContentStyle(Row()).toggleStyle(RowSwitch()).buttonStyle(Outlined()).softkeyLook()
        if scrolls { ScrollView { panels }.background(Look.page) } else { panels.background(Look.page) }
    }
}

/// The name on the left, and what it is on the right
struct Row: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(Look.quiet).multilineTextAlignment(.trailing).monospacedDigit()
        }
    }
}

struct RowSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch).controlSize(.small)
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
        let picker = Picker(title, selection: $selection) { options }.labelsHidden()
        HStack(spacing: 12) {
            Text(title).fixedSize().layoutPriority(1).accessibilityHidden(true)
            Spacer(minLength: 0)
            if isLong { ViewThatFits(in: .horizontal) { picker.fixedSize(); picker } } else { picker.fixedSize() }
        }
    }
}

struct Outlined: ButtonStyle {
    var wide = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let colour = configuration.role == .destructive ? Look.badText : Look.accent
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(colour)
            .padding(.horizontal, 12).padding(.vertical, 5).frame(maxWidth: wide ? .infinity : nil).frame(minHeight: wide ? 32 : 26)
            .background(configuration.isPressed ? colour.opacity(0.14) : .clear, in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(colour))
            .contentShape(.rect(cornerRadius: 4)).contentShape(.focusEffect, .rect(cornerRadius: 4)).opacity(isEnabled ? 1 : 0.45)
    }
}

struct Filled: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 5).frame(minHeight: 26)
            .background(Look.filled.opacity(configuration.isPressed ? 0.8 : 1), in: .rect(cornerRadius: 4))
            .contentShape(.rect(cornerRadius: 4)).contentShape(.focusEffect, .rect(cornerRadius: 4)).opacity(isEnabled ? 1 : 0.45)
    }
}

/// A line icon in a rounded square, with a ring that says how it is
struct Face: View {
    let symbol: String
    var ring = Look.ring
    var size: CGFloat = 46
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .light)).foregroundStyle(Look.text)
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.2).strokeBorder(ring, lineWidth: size > 36 ? 2 : 1.5))
            .accessibilityHidden(true)
    }
}

/// A thing you can open: its face, its name and one quiet line
struct TileButton: View {
    let name: String, detail: String, symbol: String
    var ring = Look.ring
    var detailColour = Look.quiet
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Face(symbol: symbol, ring: ring).padding(.bottom, 4)
                Text(name).lineLimit(1)
                Text(detail).font(.small).foregroundStyle(detailColour).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(TilePress()).accessibilityElement(children: .combine)
    }
}

struct TilePress: ButtonStyle {
    @Local private var isOver = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(isOver || configuration.isPressed ? Look.bar : .clear, in: .rect(cornerRadius: 4))
            .contentShape(.focusEffect, .rect(cornerRadius: 4)).onHover { isOver = $0 }
    }
}

/// A heading with something on the right, over a panel's contents
struct PanelHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) { self.title = title; self.trailing = trailing() }
    var body: some View {
        HStack { Text(title).font(.heading).accessibilityAddTraits(.isHeader); Spacer(minLength: 8); trailing }
    }
}

struct LinkButton: View {
    let title: String, action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View { Button(action: action) { Text("\(title) ›").foregroundStyle(Look.accent) }.buttonStyle(.plain) }
}
