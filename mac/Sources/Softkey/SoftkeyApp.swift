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
        Window("Software Update", id: UpdateView.window) { UpdateView().environment(model) }
            .windowResizability(.contentSize).defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
        Settings { SettingsView().environment(model) }
        MenuBarExtra("Softkey", systemImage: "square.grid.3x3.topleft.filled") { MenuPanel().environment(model) }
            .menuBarExtraStyle(.window)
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
    case pages = "Pages", plugins = "Plugins", hardware = "Hardware", make = "Make a Plugin"
    var id: Self { self }
    var symbol: String {
        switch self { case .pages: "rectangle.stack"; case .plugins: "puzzlepiece.extension"; case .hardware: "cable.connector"; case .make: "hammer" }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("area") private var area = Area.pages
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
                .clipShape(.rect(cornerRadius: 10))
            ForEach(model.plugins.filter { $0.alert != nil }) { plugin in
                Label(plugin.alert ?? "", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding { model.sound.volume ?? 0 } set: { model.sound.setVolume($0) }).disabled(model.sound.volume == nil).accessibilityLabel("Volume")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            GlassEffectContainer {
                HStack(spacing: 10) {
                    round(model.sound.isMicMuted ? "mic.slash.fill" : "mic.fill", model.sound.isMicMuted ? "Mic Off" : "Mic On", tint: model.sound.isMicMuted ? .red : nil) { model.toggleMic() }
                    round(model.pad.look.backlight ? "sun.max.fill" : "sun.max", "Backlight") { model.setBacklight(!model.pad.look.backlight) }
                    round("house.fill", "Home") { model.go(.home) }
                    round("macwindow", "Open") {
                        openWindow(id: "main")
                        NSApp.activate()
                    }
                }
            }
            if case .ready(let update) = model.updating.state { UpdateButton(title: "Softkey \(update.version) Is Ready…") }
            HStack {
                UnitLabel()
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16).frame(width: 332)
    }

    private func round(_ symbol: String, _ name: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        VStack(spacing: 5) {
            Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 34, height: 34) }
                .foregroundStyle(tint ?? .primary).buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(name)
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
