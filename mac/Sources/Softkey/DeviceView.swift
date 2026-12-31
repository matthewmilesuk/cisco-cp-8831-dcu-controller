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

/// The dial pad as an object. Its keys work.
struct DeviceView: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat = 540
    private var u: CGFloat { width / 560 }
    private var look: DialPad.Look { model.pad.look }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 38 * u, style: .continuous)
        VStack(spacing: 0) {
            glass
            keypad.padding(.horizontal, 34 * u).padding(.top, 22 * u).padding(.bottom, 30 * u)
        }
        .frame(width: width)
        .background(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.19)], startPoint: .top, endPoint: .bottom))
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.03), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.28), radius: 34 * u, y: 26 * u)
        .shadow(color: .black.opacity(0.22), radius: 5 * u, y: 3 * u)
        .environment(\.colorScheme, .dark)
    }

    private var glass: some View {
        VStack(spacing: 18 * u) {
            Screen(bitmap: look.screen, lit: look.backlight, width: width - 84 * u)
                .clipShape(.rect(cornerRadius: 3))
                .overlay {  // light falling across the glass
                    LinearGradient(stops: [.init(color: .white.opacity(0.13), location: 0), .init(color: .white.opacity(0.03), location: 0.38), .init(color: .clear, location: 0.385)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing).allowsHitTesting(false)
                }
                .shadow(color: Color(red: 0.36, green: 0.66, blue: 1).opacity(look.backlight ? 0.55 : 0), radius: 20 * u)
                .accessibilityLabel("The dial pad’s screen")
            HStack(spacing: 0) {
                ForEach([Key.soft1, .soft2, .soft3, .soft4], id: \.self) { key in
                    cap(key, height: 24, radius: 8) { Color.clear }.frame(width: 78 * u).frame(maxWidth: .infinity)
                }
            }.frame(width: width - 84 * u)
        }
        .padding(.top, 34 * u).padding(.bottom, 20 * u)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Color(white: 0.075), Color(white: 0.04)], startPoint: .top, endPoint: .bottom))
    }

    private var keypad: some View {
        HStack(alignment: .top, spacing: 26 * u) {
            VStack(spacing: 10 * u) {
                symbol(.volumeUp, "plus")
                symbol(.volumeDown, "minus")
                Color.clear.frame(height: 42 * u)
                symbol(.mute, "mic.slash.fill", light: look.light.lightsMuteKey ? .first : .off)
            }.frame(width: 78 * u)
            Grid(horizontalSpacing: 10 * u, verticalSpacing: 10 * u) {
                GridRow { digit(.one, ""); digit(.two, "ABC"); digit(.three, "DEF") }
                GridRow { digit(.four, "GHI"); digit(.five, "JKL"); digit(.six, "MNO") }
                GridRow { digit(.seven, "PQRS"); digit(.eight, "TUV"); digit(.nine, "WXYZ") }
                GridRow { digit(.star, ""); digit(.zero, ""); digit(.hash, "") }
            }
            VStack(spacing: 10 * u) {
                symbol(.up, "chevron.up")
                symbol(.ok, "circle.fill", size: 10)
                symbol(.down, "chevron.down")
                symbol(.call, "phone.fill", light: look.light)
            }.frame(width: 78 * u)
        }
    }

    private func digit(_ key: Key, _ letters: String) -> some View {
        cap(key) {
            HStack(spacing: 5 * u) {
                Text(key.rawValue).font(.system(size: 20 * u, weight: .medium, design: .rounded))
                if !letters.isEmpty { Text(letters).font(.system(size: 9 * u, weight: .semibold)).opacity(0.6) }
            }
        }
    }

    private func symbol(_ key: Key, _ name: String, size: CGFloat = 15, light: Light = .off) -> some View {
        // Drawn as the notes describe it: red, green, blue
        let glow = light == .off ? nil : Color(red: Double(light.bytes[0]) / 255, green: Double(light.bytes[1]) / 255, blue: Double(light.bytes[2]) / 255)
        return cap(key) {
            Image(systemName: name).font(.system(size: size * u, weight: .semibold))
                .foregroundStyle(glow ?? .white.opacity(0.92)).shadow(color: glow ?? .clear, radius: 7)
        }
    }

    private func cap<Label: View>(_ key: Key, height: CGFloat = 42, radius: CGFloat = 11, @ViewBuilder label: () -> Label) -> some View {
        Button { model.pad.press(key) } label: { label().frame(maxWidth: .infinity).frame(height: height * u) }
            .buttonStyle(Cap(radius: radius * u, unit: u, held: model.pad.held.contains(key)))
            .accessibilityLabel(key.name)
    }
}

private struct Cap: ButtonStyle {
    let radius: CGFloat, unit: CGFloat, held: Bool
    func makeBody(configuration: Configuration) -> some View {
        let down = held || configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label.foregroundStyle(.white.opacity(0.94))
            .background(shape.fill(down ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(LinearGradient(colors: [Color(white: 0.245), Color(white: 0.155)], startPoint: .top, endPoint: .bottom))))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(down ? 0.2 : 0.55), radius: down ? 1 : 2.5 * unit, y: down ? 0 : 2.5 * unit)
            .contentShape(shape)
    }
}

/// The dial pad on a desk, lit by its own screen
struct Stage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        GeometryReader { room in
            DeviceView(width: min(540, room.size.width - 60, (room.size.height - 60) * 1.03))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            Color(nsColor: .windowBackgroundColor).overlay {
                Ellipse().fill(Color(red: 0.36, green: 0.66, blue: 1)).frame(width: 760, height: 460)
                    .blur(radius: 130).opacity(model.pad.look.backlight ? 0.42 : 0).offset(y: -120)
            }
            .animation(.easeOut(duration: 0.4), value: model.pad.look.backlight)
            .clipped().ignoresSafeArea()
        }
    }
}
