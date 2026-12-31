import DCUKit
import SwiftUI

@main struct SoftkeyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("Softkey", id: "main") {
            MainView().environment(model)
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
    /// The values above are saved, so they stay as they were
    var title: String { switch self { case .pages: "Keys"; case .make: "Make a plugin"; default: rawValue } }
    var symbol: String {
        switch self { case .overview: "house"; case .pages: "circle.grid.3x3"; case .plugins: "puzzlepiece.extension"; case .hardware: "cable.connector"; case .make: "hammer" }
    }
}

struct MainView: View {
    /// The smallest room beside the sidebar. Set on what is in the window, never on the window as a whole: that and a side panel together stop the app when it is made narrower.
    static let least = CGSize(width: 648, height: 600)
    @Environment(AppModel.self) private var model
    @SceneStorage("area") private var area = Area.overview
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Area?> { area } set: { area = $0 ?? area }) {
                ForEach(Area.allCases) { area in
                    Label(area.title, systemImage: area.symbol).tag(area)
                        .badge(area == .plugins ? model.plugins.filter { if case .stopped = $0.status { true } else { false } }.count : 0)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 186, max: 240)
        } detail: {
            switch area {
            case .overview: OverviewView { area = $0 }.frame(minWidth: Self.least.width, minHeight: Self.least.height)
            case .pages: KeysView()
            case .plugins: PluginsView()
            case .hardware: HardwareView().frame(minWidth: Self.least.width, minHeight: Self.least.height)
            case .make: MakeView().frame(minWidth: Self.least.width, minHeight: Self.least.height)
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
        VStack(alignment: .leading, spacing: Design.gap3) {
            Screen(bitmap: model.pad.look.screen, lit: model.pad.look.backlight, width: 308).clipShape(.rect(cornerRadius: 2))
            ForEach(model.plugins.filter { $0.alert != nil }) { Note(text: $0.alert ?? "") }
            HStack(spacing: Design.gap2) {
                Image(systemName: "speaker").foregroundStyle(.tone(Design.text3)).accessibilityHidden(true)
                Slider(value: Binding { model.sound.volume ?? 0 } set: { model.sound.setVolume($0) }).disabled(model.sound.volume == nil).accessibilityLabel("Volume")
                Text(model.sound.volume.map(Say.percent) ?? "-").foregroundStyle(.tone(Design.text3)).frame(width: 40, alignment: .trailing)
            }
            HStack(alignment: .top, spacing: 0) {
                TileButton(name: "Microphone", detail: !model.sound.hasMic ? "None" : model.sound.isMicMuted ? "Muted" : "On", symbol: model.sound.isMicMuted ? "mic.slash" : "mic", width: 74) { model.toggleMic() }
                Spacer(minLength: 0)
                TileButton(name: "Backlight", detail: model.pad.look.backlight ? "On" : "Off", symbol: "sun.max", width: 74) { model.setBacklight(!model.pad.look.backlight) }
                Spacer(minLength: 0)
                TileButton(name: "Go home", detail: "Dial pad", symbol: "house", width: 74) { model.go(.home) }
                Spacer(minLength: 0)
                TileButton(name: "Open", detail: "Softkey", symbol: "macwindow", width: 74) {
                    openWindow(id: "main")
                    NSApp.activate()
                }
            }
            if case .ready(let update) = model.updating.state { UpdateButton(title: "Softkey \(update.version) is ready").buttonStyle(Outlined()) }
            Hairline()
            HStack {
                Text("Dial pad")
                UnitLabel().labelStyle(.titleOnly)
                Spacer()
                Button("Quit Softkey") { NSApp.terminate(nil) }.buttonStyle(Plain())
            }
        }
        .padding(Design.gap3).frame(width: 332).softkeyLook().background(Color(Design.bg))
    }
}

/// Whether a dial pad is there, in a few words
struct UnitLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        switch model.unit {
        case .real: Label("Plugged in", systemImage: "checkmark.circle").foregroundStyle(.tone(Design.goodText))
        case .pretend: Label("Pretend", systemImage: "wand.and.sparkles").foregroundStyle(.tone(Design.text3))
        case .missing: Label("Not plugged in", systemImage: "cable.connector.slash").foregroundStyle(.tone(Design.text3))
        case .refused: Label("Can’t be used", systemImage: "exclamationmark.triangle").foregroundStyle(.tone(Design.warnText))
        }
    }
}
