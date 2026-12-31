import DCUKit
import SwiftUI

struct PagesView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("inspector") private var inspector = true

    private var selection: Binding<String?> {
        Binding {
            switch model.route { case .home: "home"; case .more: "more"; case .page(let page): page.rawValue }
        } set: { chosen in
            // After the list has finished with the click, as this changes what is in it
            Task { switch chosen { case "home": model.go(.home); case "more": model.go(.more); case let id?: model.go(.page(PageID(rawValue: id))); case nil: break } }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: selection) {
                Section("On the Keys") {
                    row("Home", "Centre Key", .home).tag("home")
                    ForEach(0..<3, id: \.self) { i in if let page = model.page(on: .soft(i)) { row(page, Slot.soft(i).name) } }
                    row("More", "Soft Key 4", .more).tag("more")
                }
                let numbered = (1...9).filter { model.page(on: .number($0)) != nil }
                if !numbered.isEmpty { Section("In More") { ForEach(numbered, id: \.self) { n in row(model.page(on: .number(n))!, Slot.number(n).name) } } }
                let spare = model.allPages.filter { model.slot(of: $0) == nil }
                if !spare.isEmpty { Section("Not on a Key") { ForEach(spare, id: \.self) { row($0, model.plugin(of: $0)?.manifest.name ?? "") } } }
            }
            .listStyle(.inset).scrollContentBackground(.hidden).background(Look.page).frame(width: 232)
            Divider()
            Stage()
        }
        .softkeyLook().background(Look.page)
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup {
                Button("Backlight", systemImage: model.pad.look.backlight ? "sun.max.fill" : "sun.max") { model.setBacklight(!model.pad.look.backlight) }
                    .help("Turn the backlight on or off")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem { Button("Inspector", systemImage: "sidebar.trailing") { inspector.toggle() }.help("Show or hide the settings") }
        }
        .inspector(isPresented: $inspector) { details.inspectorColumnWidth(min: 250, ideal: 280, max: 340) }
    }

    private func row(_ page: PageID, _ place: String) -> some View { row(model.name(of: page), place, .page(page)).tag(page.rawValue) }

    private func row(_ name: String, _ place: String, _ route: AppModel.Route) -> some View {
        HStack(spacing: 11) {
            Screen(bitmap: model.bitmap(for: route), width: 76).clipShape(.rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                Text(place).font(.small).foregroundStyle(Look.quiet).lineLimit(1)
            }
        }.padding(.vertical, 3)
    }

    private var title: String {
        switch model.route { case .home: "Home"; case .more: "More"; case .page(let page): model.name(of: page) }
    }
    private var subtitle: String {
        if case .page(let page) = model.route { model.plugin(of: page)?.manifest.name ?? "" } else { "Built in" }
    }

    @ViewBuilder private var details: some View {
        if case .page(let page) = model.route, let plugin = model.plugin(of: page) {
            Form {
                Section {
                    Choice("Opens With", selection: Binding { model.slot(of: page) } set: { model.put(page, on: $0) }, isLong: true) {
                        Text("No Key").tag(Slot?.none)
                        Divider()
                        ForEach(Slot.all, id: \.self) { slot in
                            let other = model.page(on: slot)
                            Text(other == nil || other == page ? slot.name : "\(slot.name) (replaces \(model.name(of: other!)))").tag(Slot?.some(slot))
                        }
                    }
                }
                PluginSettings(plugin: plugin)
            }.formStyle(PanelForm())
        } else {
            Form {
                Section {
                    ForEach(0..<3, id: \.self) { i in
                        Choice(Slot.soft(i).name, selection: Binding { model.page(on: .soft(i)) } set: { choose($0, on: .soft(i)) }) { choices }
                    }
                } header: { Text("Under the Screen") } footer: { Text("Soft key 4 always opens More.") }
                Section("Number Keys, in More") {
                    ForEach(1...9, id: \.self) { n in
                        Choice("\(n)", selection: Binding { model.page(on: .number(n)) } set: { choose($0, on: .number(n)) }) { choices }
                    }
                }
            }.formStyle(PanelForm())
        }
    }

    @ViewBuilder private var choices: some View {
        Text("Nothing").tag(PageID?.none)
        Divider()
        ForEach(model.allPages, id: \.self) { Text(model.name(of: $0)).tag(PageID?.some($0)) }
    }

    private func choose(_ page: PageID?, on slot: Slot) {
        if let old = model.page(on: slot) { model.put(old, on: nil) }
        if let page { model.put(page, on: slot) }
    }
}

/// A plugin's own settings, and how it is getting on
struct PluginSettings: View {
    @Environment(AppModel.self) private var model
    let plugin: Plugin
    var title: String?
    private var calendar: CalendarPlugin? { plugin.inside as? CalendarPlugin }
    var body: some View {
        Section(title ?? plugin.manifest.name) {
            ForEach(plugin.manifest.settings ?? [], id: \.key) { setting in
                if let calendar, setting.key == CalendarPlugin.skip { CalendarChoices(plugin: plugin, calendar: calendar, setting: setting) }
                else { SettingField(plugin: plugin, setting: setting).id("\(plugin.id)/\(setting.key)") }
            }
            if let keys = plugin.manifest.everywhereKeys {
                Toggle("Use \(keys) on Every Page", isOn: Binding { model.mayUseKeys(plugin) } set: { model.setMayUseKeys(plugin, $0) })
            }
            LabeledContent("Status") {
                switch plugin.status {
                case .running where calendar?.access == .refused: Text("No access").foregroundStyle(Look.amberText)
                case .running where calendar?.access == .notAsked: Text("Waiting for your answer")
                case .running: Text("Running").foregroundStyle(Look.goodText)
                case .off: Text("Off")
                case .stopped(let why): Text(why).foregroundStyle(Look.badText)
                }
            }
        }
    }
}

/// A switch for each calendar, or what to do if they can't be seen
struct CalendarChoices: View {
    @Environment(AppModel.self) private var model
    let plugin: Plugin
    let calendar: CalendarPlugin
    let setting: Manifest.Setting

    private var skipped: [String] { model.setting(setting, of: plugin).split(separator: "\n").map(String.init) }

    var body: some View {
        if plugin.status == .off {
            Text("Turn it on to choose your calendars. macOS will ask if Softkey may see them.").foregroundStyle(Look.quiet)
        } else if calendar.access == .refused {
            VStack(alignment: .leading, spacing: 10) {
                Text("Softkey isn’t allowed to see your calendars. In Privacy & Security, choose Calendars and give Softkey full access. It only reads them.").fixedSize(horizontal: false, vertical: true)
                Button("Open Calendar Privacy Settings") { NSWorkspace.shared.open(MacCalendars.settings) }
            }.padding(.vertical, 4)
        } else {
            if !calendar.calendars.isEmpty { Text("Calendars to Show").foregroundStyle(Look.quiet) }
            ForEach(calendar.calendars) { one in
                Toggle(one.name, isOn: Binding { !skipped.contains(one.id) } set: { show in
                    model.change(setting, of: plugin, to: (skipped.filter { $0 != one.id } + (show ? [] : [one.id])).joined(separator: "\n"))
                })
            }
        }
    }
}

extension Manifest {
    /// "Volume Up and Mute", or nil if it only wants keys on its own pages
    var everywhereKeys: String? {
        let keys = Key.allCases.filter(wants).map(\.name.capitalized)
        return keys.isEmpty ? nil : keys.formatted(.list(type: .and))
    }
}

struct SettingField: View {
    @Environment(AppModel.self) private var model
    let plugin: Plugin
    let setting: Manifest.Setting
    @Local private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        switch setting.kind {
        case .toggle:
            Toggle(setting.label, isOn: Binding { model.setting(setting, of: plugin) == "true" } set: { model.change(setting, of: plugin, to: $0 ? "true" : "false") })
        case .choice:
            Choice(setting.label, selection: Binding { model.setting(setting, of: plugin) } set: { model.change(setting, of: plugin, to: $0) }) {
                ForEach(setting.options ?? [], id: \.self) { Text($0) }
            }
        case .lines:
            VStack(alignment: .leading, spacing: 6) {
                Text(setting.label)
                TextEditor(text: $text).font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 96).padding(2)
                    .inputBox(focused: editing).focused($editing).accessibilityLabel(setting.label)
                if let hint = setting.hint { Text(hint).font(.small).foregroundStyle(Look.quiet) }
            }
            .onAppear { text = model.setting(setting, of: plugin) }
            .onDisappear(perform: save)
            .onChange(of: editing) { if !editing { save() } }
        case .text, .secret:
            VStack(alignment: .leading, spacing: 6) {
                Text(setting.label).accessibilityHidden(true)
                Group {
                    if setting.kind == .secret { SecureField(setting.label, text: $text, prompt: Text("Kept in your keychain")) } else { TextField(setting.label, text: $text, prompt: Text("")) }
                }.labelsHidden().inputBox(focused: editing)
                if let hint = setting.hint { Text(hint).font(.small).foregroundStyle(Look.quiet) }
            }
            .focused($editing)
            .onAppear { text = model.setting(setting, of: plugin) }
            .onSubmit(save)
            .onChange(of: editing) { if !editing { save() } }
        }
    }
    private func save() { if text != model.setting(setting, of: plugin) { model.change(setting, of: plugin, to: text) } }
}
