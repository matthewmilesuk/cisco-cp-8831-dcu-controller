import DCUKit
import SwiftUI

/// What each key opens, in a list. Choosing one shows it on the dial pad, with its settings beside it.
struct KeysView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("inspector") private var showsPanel = true
    /// A key with nothing on it, which has no page to show
    @Local private var spare: Slot?

    private enum Row: Hashable { case home, more, page(PageID), empty(Slot) }

    private var selection: Binding<Row?> {
        Binding {
            if let spare, model.page(on: spare) == nil { return .empty(spare) }
            return switch model.route { case .home: .home; case .more: .more; case .page(let page): .page(page) }
        } set: { chosen in
            // After the list has finished with the click, as this changes what is in it
            Task {
                if case .empty(let slot) = chosen { return spare = slot }
                spare = nil
                switch chosen { case .home: model.go(.home); case .more: model.go(.more); case .page(let page): model.go(.page(page)); default: break }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ListHead { Text("Key").frame(width: 120, alignment: .leading); Text("Opens").frame(maxWidth: .infinity, alignment: .leading); Text("From").frame(width: 130, alignment: .leading) }
            List(selection: selection) {
                row("Centre key", "Home", "Softkey").tag(Row.home)
                ForEach((0..<3).map(Slot.soft), id: \.self) { slot($0) }
                row("Soft key 4", "More", "Softkey").tag(Row.more)
                ForEach((1...9).map(Slot.number), id: \.self) { slot($0) }
                ForEach(model.allPages.filter { model.slot(of: $0) == nil }, id: \.self) { page in
                    row("-", model.name(of: page), model.plugin(of: page)?.manifest.name ?? "-").tag(Row.page(page)).help("Not on a key yet")
                }
            }.plainRows()
        }
        .frame(minWidth: MainView.least.width - Design.sidePanel, maxWidth: .infinity, minHeight: MainView.least.height, maxHeight: .infinity)
        .onChange(of: model.route) { spare = nil }
        .softkeyLook().background(Color(Design.bg))
        .navigationTitle(Area.pages.title).navigationSubtitle("")
        .toolbar {
            ToolbarItemGroup {
                Button("Backlight", systemImage: model.pad.look.backlight ? "sun.max.fill" : "sun.max") { model.setBacklight(!model.pad.look.backlight) }
                    .help("Turn the backlight on or off")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem { Button("Inspector", systemImage: "sidebar.trailing") { showsPanel.toggle() }.help("Show or hide the dial pad and settings") }
        }
        .inspector(isPresented: $showsPanel) { panel.frame(minWidth: 340, maxWidth: .infinity).inspectorColumnWidth(min: 340, ideal: Design.sidePanel, max: 460) }
    }

    private func slot(_ slot: Slot) -> some View {
        let page = model.page(on: slot)
        return row(slot.name, page.map(model.name(of:)) ?? "-", page.flatMap { model.plugin(of: $0)?.manifest.name } ?? "-").tag(page.map(Row.page) ?? .empty(slot))
    }

    private func row(_ key: String, _ name: String, _ from: String) -> some View {
        HStack(spacing: Design.gap2) {
            Text(key).rowInk(Design.text2).frame(width: 120, alignment: .leading)
            Text(name).rowInk(name == "-" ? Design.text3 : Design.text1).frame(maxWidth: .infinity, alignment: .leading)
            Text(from).rowInk(Design.text3).frame(width: 130, alignment: .leading)
        }.lineLimit(1).listRow()
    }

    @ViewBuilder private var panel: some View {
        Form {
            Section { DeviceView(width: 320).frame(maxWidth: .infinity) } header: { Text(title) }
            if case .empty(let slot)? = selection.wrappedValue {
                Section { choice("Opens", slot) } header: { Text(slot.name) } footer: { Text("Nothing is on this key yet.") }
            } else if case .page(let page) = model.route, let plugin = model.plugin(of: page) {
                Section("Which key opens it") {
                    Choice("Opens with", selection: Binding { model.slot(of: page) } set: { model.put(page, on: $0) }, isLong: true) {
                        Text("No key").tag(Slot?.none)
                        Divider()
                        ForEach(Slot.all, id: \.self) { slot in
                            let other = model.page(on: slot)
                            Text(other == nil || other == page ? slot.name : "\(slot.name) (replaces \(model.name(of: other!)))").tag(Slot?.some(slot))
                        }
                    }
                }
                PluginSettings(plugin: plugin)
            } else {
                Section { ForEach(0..<3, id: \.self) { choice(Slot.soft($0).name, .soft($0)) } } header: { Text("Under the screen") } footer: { Text("Soft key 4 always opens More.") }
                Section { ForEach(1...9, id: \.self) { choice("\($0)", .number($0)) } } header: { Text("Number keys") } footer: { Text("These work after you press More.") }
            }
        }.formStyle(CardForm(isSide: true))
    }

    private var title: String { switch model.route { case .home: "Home"; case .more: "More"; case .page(let page): model.name(of: page) } }

    private func choice(_ name: String, _ slot: Slot) -> some View {
        Choice(name, selection: Binding { model.page(on: slot) } set: { choose($0, on: slot) }) {
            Text("Nothing").tag(PageID?.none)
            Divider()
            ForEach(model.allPages, id: \.self) { Text(model.name(of: $0)).tag(PageID?.some($0)) }
        }
    }

    private func choose(_ page: PageID?, on slot: Slot) {
        if let old = model.page(on: slot) { model.put(old, on: nil) }
        if let page { model.put(page, on: slot) }
    }
}

/// The headings over a list. The list itself is the Mac's own, so the arrow keys and VoiceOver work as they do everywhere.
struct ListHead<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Design.gap2) { content }.font(.heading).foregroundStyle(.tone(Design.text1)).padding(.horizontal, Design.gap5).frame(height: 28)
            Hairline()
        }.accessibilityHidden(true)
    }
}
extension View {
    func listRow() -> some View { frame(height: Design.row - 1).listRowInsets(EdgeInsets(top: 0, leading: Design.gap2, bottom: 0, trailing: Design.gap2)).listRowSeparatorTint(Color(Design.line)) }
    func plainRows() -> some View { listStyle(.inset(alternatesRowBackgrounds: false)).scrollContentBackground(.hidden).background(Color(Design.bg)).environment(\.defaultMinListRowHeight, Design.row) }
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
                Toggle("Use \(keys) on every page", isOn: Binding { model.mayUseKeys(plugin) } set: { model.setMayUseKeys(plugin, $0) })
            }
            LabeledContent("State") {
                switch plugin.status {
                case .running where calendar?.access == .refused: Text("No access").foregroundStyle(.tone(Design.warnText))
                case .running where calendar?.access == .notAsked: Text("Waiting for your answer")
                case .running where plugin.alert != nil: Text(plugin.alert!).foregroundStyle(.tone(Design.warnText))
                case .running: Text("Working").foregroundStyle(.tone(Design.goodText))
                case .off: Text("Off")
                case .stopped(let why): Text(why).foregroundStyle(.tone(Design.badText))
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
            Text("Turn it on to choose your calendars. macOS will ask if Softkey may see them.").foregroundStyle(.tone(Design.text3))
        } else if calendar.access == .refused {
            VStack(alignment: .leading, spacing: 10) {
                Text("Softkey isn’t allowed to see your calendars. In Privacy & Security, choose Calendars and give Softkey full access. It only reads them.").fixedSize(horizontal: false, vertical: true)
                Button("Open calendar privacy settings") { NSWorkspace.shared.open(MacCalendars.settings) }
            }.padding(.vertical, 4)
        } else {
            if !calendar.calendars.isEmpty { Text("Calendars to show").font(.label).foregroundStyle(.tone(Design.text3)) }
            ForEach(calendar.calendars) { one in
                Toggle(one.name, isOn: Binding { !skipped.contains(one.id) } set: { show in
                    model.change(setting, of: plugin, to: (skipped.filter { $0 != one.id } + (show ? [] : [one.id])).joined(separator: "\n"))
                })
            }
        }
    }
}

extension Manifest {
    /// "volume up and mute", or nil if it only wants keys on its own pages
    var everywhereKeys: String? {
        let keys = Key.allCases.filter(wants).map { $0.name.lowercased() }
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
            VStack(alignment: .leading, spacing: Design.gap1) {
                Text(setting.label).font(.label).foregroundStyle(.tone(Design.text3)).accessibilityHidden(true)
                TextEditor(text: $text).font(.body13).scrollContentBackground(.hidden).frame(height: 96)
                    .inputBox(focused: editing).focused($editing).accessibilityLabel(setting.label)
                if let hint = setting.hint { Text(hint).font(.label).foregroundStyle(.tone(Design.text3)).fixedSize(horizontal: false, vertical: true) }
            }
            .onAppear { text = model.setting(setting, of: plugin) }
            .onDisappear(perform: save)
            .onChange(of: editing) { if !editing { save() } }
        case .text, .secret:
            VStack(alignment: .leading, spacing: Design.gap1) {
                Text(setting.label).font(.label).foregroundStyle(.tone(Design.text3)).accessibilityHidden(true)
                Group {
                    if setting.kind == .secret { SecureField(setting.label, text: $text, prompt: Text("Kept in your keychain")) } else { TextField(setting.label, text: $text, prompt: Text("")) }
                }.labelsHidden().inputBox(focused: editing)
                if let hint = setting.hint { Text(hint).font(.label).foregroundStyle(.tone(Design.text3)).fixedSize(horizontal: false, vertical: true) }
            }
            .focused($editing)
            .onAppear { text = model.setting(setting, of: plugin) }
            .onSubmit(save)
            .onChange(of: editing) { if !editing { save() } }
        }
    }
    private func save() { if text != model.setting(setting, of: plugin) { model.change(setting, of: plugin, to: text) } }
}
