import DCUKit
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
                Toggle("Open at login", isOn: Binding { opensAtLogin } set: { change($0) })
                if let problem {
                    Note(text: problem)
                    if SMAppService.mainApp.status == .requiresApproval { Button("Open login items") { SMAppService.openSystemSettingsLoginItems() } }
                }
            }
            Section("Screen") {
                Choice("Turn the backlight off after", selection: $model.dimAfter) {
                    ForEach([1, 5, 15, 30, 60], id: \.self) { Text($0 == 1 ? "1 minute" : $0 == 60 ? "1 hour" : "\($0) minutes").tag($0) }
                    Divider()
                    Text("Never").tag(0)
                }
                Choice("Clock", selection: $model.clockStyle) {
                    Text("Same as this Mac").tag(AppModel.ClockStyle.system)
                    Text("24-hour").tag(AppModel.ClockStyle.h24)
                    Text("12-hour").tag(AppModel.ClockStyle.h12)
                }
            }
            Section {
                Toggle("Volume keys change the Mac’s volume", isOn: $model.volumeKeys)
                Toggle("Mute key mutes the microphone", isOn: $model.muteKey)
            } header: { Text("Keys") } footer: { Text("These work from any page. Turn one off to let plugins use that key instead.") }
            Section {
                LabeledContent("Version \(Updating.version)") { UpdateButton(title: "Check for updates") }
                Toggle("Check every day", isOn: $model.checksDaily)
            } header: { Text("Updates") } footer: { Text("Softkey looks at this project’s releases on GitHub. Nothing is installed until you say so.") }
        }
        .formStyle(CardForm(scrolls: false)).frame(width: 460).fixedSize(horizontal: false, vertical: true)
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
