import DCUKit
import SwiftUI

@main struct SoftkeyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("Softkey", id: "main") {
            MainView().environment(model).frame(minWidth: 1020, minHeight: 660)
        }
        .defaultSize(width: 1300, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Dial Pad") {
                Button("Home") { model.go(.home) }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("More") { model.go(.more) }.keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button(model.pad.look.backlight ? "Turn Backlight Off" : "Turn Backlight On") { model.pad.look.backlight.toggle() }.keyboardShortcut("b")
                Toggle("Use a Pretend Dial Pad", isOn: Binding { model.usesPretend } set: { model.usesPretend = $0 })
                Divider()
                Button("Reload Plugins") { model.loadPlugins() }.keyboardShortcut("r")
            }
        }
        MenuBarExtra("Softkey", systemImage: "square.grid.3x3.topleft.filled") { MenuPanel().environment(model) }
            .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        Snapshot.takeIfAsked()
        #endif
    }
    // It carries on in the menu bar
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

enum Area: String, CaseIterable, Identifiable {
    case pages = "Pages", plugins = "Plugins", hardware = "Hardware", make = "Make a Plugin"
    var id: Self { self }
    var symbol: String {
        switch self { case .pages: "rectangle.stack"; case .plugins: "puzzlepiece.extension"; case .hardware: "cable.connector"; case .make: "hammer" }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("area") private var area = Area.pages

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Area?> { area } set: { area = $0 ?? area }) {
                ForEach(Area.allCases) { area in
                    Label(area.rawValue, systemImage: area.symbol).tag(area)
                        .badge(area == .plugins ? model.plugins.filter { if case .stopped = $0.status { true } else { false } }.count : 0)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 186, max: 240)
        } detail: {
            switch area {
            case .pages: PagesView()
            case .plugins: PluginsView()
            case .hardware: HardwareView()
            case .make: MakeView()
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.show)) { area = $0.object as? Area ?? area }
        #endif
    }
}

struct MenuPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 14) {
            Screen(bitmap: model.pad.look.screen, lit: model.pad.look.backlight, width: 300)
                .clipShape(.rect(cornerRadius: 10))
            GlassEffectContainer {
                HStack(spacing: 10) {
                    round("house.fill", "Home") { model.go(.home) }
                    round("square.grid.3x3.fill", "More") { model.go(.more) }
                    round(model.pad.look.backlight ? "sun.max.fill" : "sun.max", "Backlight") { model.pad.look.backlight.toggle() }
                    round("macwindow", "Open") {
                        openWindow(id: "main")
                        NSApp.activate()
                    }
                }
            }
            HStack {
                UnitLabel()
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16).frame(width: 332)
    }

    private func round(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 5) {
            Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 34, height: 34) }
                .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(name)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}

/// Whether a dial pad is there, in a few words
struct UnitLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        switch model.unit {
        case .real: Label("Dial pad connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .pretend: Label("Pretend dial pad", systemImage: "wand.and.sparkles").foregroundStyle(.secondary)
        case .missing: Label("No dial pad plugged in", systemImage: "cable.connector.slash").foregroundStyle(.secondary)
        case .refused: Label("Can’t use the dial pad", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}
