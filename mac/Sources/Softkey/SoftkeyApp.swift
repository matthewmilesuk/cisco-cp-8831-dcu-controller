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
            CommandGroup(after: .appInfo) { UpdateButton().environment(model) }
            CommandMenu("Dial Pad") {
                DialPadMenu().environment(model)
            }
        }
        Window("Software Update", id: UpdateView.window) { UpdateView().environment(model) }
            .windowResizability(.contentSize).defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
        Settings { SettingsView().environment(model) }
        MenuBarExtra("Softkey", systemImage: "square.grid.3x3.topleft.filled") { MenuPanel().environment(model) }
            .menuBarExtraStyle(.window)
    }
}

/// A view of its own, so a new screen on the dial pad doesn't rebuild every menu and window
private struct DialPadMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Home") { model.go(.home) }.keyboardShortcut("h", modifiers: [.command, .shift])
        Button("More") { model.go(.more) }.keyboardShortcut("m", modifiers: [.command, .shift])
        Divider()
        Button(model.pad.look.backlight ? "Turn Backlight Off" : "Turn Backlight On") { model.setBacklight(!model.pad.look.backlight) }.keyboardShortcut("b")
        Button(model.sound.isMicMuted ? "Unmute Microphone" : "Mute Microphone") { model.toggleMic() }.keyboardShortcut("m", modifiers: [.command, .option])
        Toggle("Use a Pretend Dial Pad", isOn: Binding { model.usesPretend } set: { model.usesPretend = $0 })
        Divider()
        Button("Reload Plugins") { model.loadPlugins() }.keyboardShortcut("r")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.updating.finish()
        #if DEBUG
        Snapshot.takeIfAsked()
        #endif
        // Opened at login, it goes quietly to the menu bar
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == kAEOpenApplication, event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { AppModel.shared.quit() } }
    // It carries on in the menu bar
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

enum Area: String, CaseIterable, Identifiable {
    case overview = "Overview", pages = "Pages", plugins = "Plugins", hardware = "Hardware", make = "Make a Plugin"
    var id: Self { self }
    var symbol: String {
        switch self { case .overview: "house"; case .pages: "rectangle.stack"; case .plugins: "puzzlepiece.extension"; case .hardware: "cable.connector"; case .make: "hammer" }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("area") private var area = Area.overview
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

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
            case .overview: OverviewView { area = $0 }
            case .pages: PagesView()
            case .plugins: PluginsView()
            case .hardware: HardwareView()
            case .make: MakeView()
            }
        }
        .onChange(of: model.updating.wantsWindow, initial: true) {
            guard model.updating.wantsWindow else { return }
            model.updating.wantsWindow = false
            openWindow(id: UpdateView.window)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.settings)) { _ in openSettings() }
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
                .clipShape(.rect(cornerRadius: 4))
            ForEach(model.plugins.filter { $0.alert != nil }) { plugin in
                Label(plugin.alert ?? "", systemImage: "exclamationmark.circle").foregroundStyle(Look.amberText).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding { model.sound.volume ?? 0 } set: { model.sound.setVolume($0) }).disabled(model.sound.volume == nil).accessibilityLabel("Volume")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                    round(model.sound.isMicMuted ? "mic.slash" : "mic", model.sound.isMicMuted ? "Mic Off" : "Mic On", ring: model.sound.isMicMuted ? Look.bad : nil) { model.toggleMic() }
                    round(model.pad.look.backlight ? "sun.max.fill" : "sun.max", "Backlight") { model.setBacklight(!model.pad.look.backlight) }
                    round("house", "Home") { model.go(.home) }
                    round("macwindow", "Open") {
                        openWindow(id: "main")
                        NSApp.activate()
                    }
            }
            if case .ready(let update) = model.updating.state { UpdateButton(title: "Softkey \(update.version) Is Ready…") }
            HStack {
                Text("Dial pad").foregroundStyle(Look.quiet)
                UnitLabel().labelStyle(.titleOnly)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(Outlined())
            }
        }
        .padding(16).frame(width: 332).softkeyLook().background(Look.page)
    }

    private func round(_ symbol: String, _ name: String, ring: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) { Face(symbol: symbol, ring: ring ?? Look.ring, size: 38); Text(name).font(.small).foregroundStyle(Look.quiet) }.frame(maxWidth: .infinity).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

/// Whether a dial pad is there, in a few words
struct UnitLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        switch model.unit {
        case .real: Label("Connected", systemImage: "checkmark.circle").foregroundStyle(Look.goodText)
        case .pretend: Label("Pretend", systemImage: "wand.and.sparkles").foregroundStyle(Look.quiet)
        case .missing: Label("Not plugged in", systemImage: "cable.connector.slash").foregroundStyle(Look.quiet)
        case .refused: Label("Can’t be used", systemImage: "exclamationmark.triangle").foregroundStyle(Look.amberText)
        }
    }
}
