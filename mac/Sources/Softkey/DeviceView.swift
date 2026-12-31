import DCUKit
import SwiftUI

/// The screen on its own
struct Screen: View {
    let bitmap: Bitmap
    var lit = true
    let width: CGFloat
    var body: some View {
        // Enlarged first with hard edges, then fitted, so the pixels stay crisp at any size
        Image(decorative: bitmap.image(lit: lit, scale: width > 200 ? 4 : 2), scale: 1)
            .resizable().interpolation(.high)
            .frame(width: width, height: width * CGFloat(Bitmap.height) / CGFloat(Bitmap.width))
    }
}

/// The dial pad, drawn flat in its own few colours. Its keys work.
struct DeviceView: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat = 392
    private var u: CGFloat { width / 380 }
    private var look: DialPad.Look { model.pad.look }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10 * u) {
                Screen(bitmap: look.screen, lit: look.backlight, width: 328 * u).clipShape(.rect(cornerRadius: 3 * u)).accessibilityLabel("The dial pad’s screen")
                HStack(spacing: 0) { ForEach([Key.soft1, .soft2, .soft3, .soft4], id: \.self) { key in cap(key, width: 54, height: 13, radius: 4) { Color.clear }.frame(maxWidth: .infinity) } }.frame(width: 328 * u)
            }.padding(.top, 18 * u).padding(.bottom, 8 * u).frame(maxWidth: .infinity).background(Color(Design.padTop))
            keypad.padding(.horizontal, 22 * u).padding(.top, 18 * u).padding(.bottom, 24 * u)
        }
        .frame(width: width).background(Color(Design.padCase)).clipShape(.rect(cornerRadius: 20 * u))
    }

    private var keypad: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 10 * u) {
                symbol(.volumeUp, "plus")
                symbol(.volumeDown, "minus")
                Color.clear.frame(width: 54 * u, height: 34 * u)
                symbol(.mute, "mic.slash", light: look.light.lightsMuteKey ? .first : .off)
            }
            Spacer(minLength: 0)
            Grid(horizontalSpacing: 8 * u, verticalSpacing: 10 * u) {
                GridRow { digit(.one, ""); digit(.two, "ABC"); digit(.three, "DEF") }
                GridRow { digit(.four, "GHI"); digit(.five, "JKL"); digit(.six, "MNO") }
                GridRow { digit(.seven, "PQRS"); digit(.eight, "TUV"); digit(.nine, "WXYZ") }
                GridRow { digit(.star, ""); digit(.zero, ""); digit(.hash, "") }
            }
            Spacer(minLength: 0)
            VStack(spacing: 10 * u) {
                symbol(.up, "chevron.up")
                symbol(.ok, "circle.fill", size: 6)
                symbol(.down, "chevron.down")
                symbol(.call, "phone", light: look.light)
            }
        }
    }

    private func digit(_ key: Key, _ letters: String) -> some View {
        cap(key, width: 58) {
            HStack(spacing: 4 * u) {
                Text(key.rawValue).font(.system(size: 14 * u))
                if !letters.isEmpty { Text(letters).font(.system(size: 8 * u)).opacity(0.75) }
            }
        }
    }

    private func symbol(_ key: Key, _ name: String, size: CGFloat = 12, light: Light = .off) -> some View {
        // Drawn as the notes describe it: red, green, blue. This is what the light is, so it isn't one of our own colours.
        let lamp = light == .off ? nil : Color(nsColor: NSColor(srgbRed: Double(light.bytes[0]) / 255, green: Double(light.bytes[1]) / 255, blue: Double(light.bytes[2]) / 255, alpha: 1))
        return cap(key, width: 54) { Image(systemName: name).font(.system(size: size * u, weight: .regular)).foregroundStyle(lamp ?? Color(Design.padMark)) }
    }

    private func cap<Label: View>(_ key: Key, width: CGFloat, height: CGFloat = 34, radius: CGFloat = 6, @ViewBuilder label: () -> Label) -> some View {
        Button { model.pad.press(key) } label: { label().frame(width: width * u, height: height * u) }
            .buttonStyle(Cap(radius: radius * u, held: model.pad.held.contains(key))).accessibilityLabel(key.name).help(key.name)
    }
}

private struct Cap: ButtonStyle {
    let radius: CGFloat, held: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.tone(Design.padMark))
            .background(Color(held || configuration.isPressed ? Design.blue : Design.padKey), in: .rect(cornerRadius: radius)).contentShape(.rect(cornerRadius: radius)).contentShape(.focusEffect, .rect(cornerRadius: radius))
    }
}
