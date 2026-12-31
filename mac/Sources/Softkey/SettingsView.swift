import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Local private var opensAtLogin = false     // asked for when it appears, as asking takes a moment
    @Local private var problem: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Open at Login", isOn: Binding { opensAtLogin } set: { change($0) })
                if let problem {
                    Text(problem).font(.small).foregroundStyle(Look.quiet)
                    if SMAppService.mainApp.status == .requiresApproval { Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() } }
                }
            }
            Section("Screen") {
                Choice("Turn Backlight Off After", selection: $model.dimAfter) {
                    ForEach([1, 5, 15, 30, 60], id: \.self) { Text($0 == 1 ? "1 minute" : $0 == 60 ? "1 hour" : "\($0) minutes").tag($0) }
                    Divider()
                    Text("Never").tag(0)
                }
                Choice("Clock", selection: $model.clockStyle) {
                    Text("Same as This Mac").tag(AppModel.ClockStyle.system)
                    Text("24-hour").tag(AppModel.ClockStyle.h24)
                    Text("12-hour").tag(AppModel.ClockStyle.h12)
                }
            }
            Section {
                Toggle("Volume Keys Change the Mac’s Volume", isOn: $model.volumeKeys)
                Toggle("Mute Key Mutes the Microphone", isOn: $model.muteKey)
            } header: { Text("Keys") } footer: { Text("These work from any page. Turn one off to let plugins use that key instead.") }
            Section {
                LabeledContent("Version \(Updating.version)") { UpdateButton() }
                Toggle("Check Every Day", isOn: $model.checksDaily)
            } header: { Text("Updates") } footer: { Text("Softkey looks at this project’s releases on GitHub. Nothing is installed until you say so.") }
        }
        .formStyle(PanelForm(scrolls: false)).frame(width: 460).fixedSize(horizontal: false, vertical: true)
        .onAppear { opensAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func change(_ on: Bool) {
        problem = nil
        // It would point at the disk image, which will not be there next time
        if on, Bundle.main.bundlePath.hasPrefix("/Volumes/") { return problem = "Move Softkey to your Applications folder first." }
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { problem = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval { problem = "macOS needs you to allow this in System Settings." }
    }
}
