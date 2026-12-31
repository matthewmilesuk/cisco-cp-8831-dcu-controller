import DCUKit
import SwiftUI
import UniformTypeIdentifiers

struct PluginsView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("plugin") private var chosen = ""
    @AppStorage("pluginPanel") private var showsPanel = true
    @Local private var choosing = false
    /// With less room, the list leaves out what each one does, as the panel says it too
    @Local private var isNarrow = false
    @Local private var linking = false
    @Local private var removing = false
    @Local private var problem: String?

    private var plugin: Plugin? { model.plugins.first { $0.id == chosen } ?? model.plugins.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.problems, id: \.self) { Note(text: "This plugin could not be loaded. The others still work. \($0)").padding([.horizontal, .top], Design.gap3) }
            if model.plugins.isEmpty {
                Missing("No plugins", "Everything on the dial pad comes from plugins. Add one from a folder or a link.") { Button("Add from a folder") { choosing = true }.buttonStyle(Plain()) }.padding(Design.gap4)
                Spacer()
            } else {
                ListHead { Text("Plugin").frame(minWidth: 176, maxWidth: isNarrow ? .infinity : 176, alignment: .leading); if !isNarrow { Text("What it does").frame(maxWidth: .infinity, alignment: .leading) }; Text("State").frame(width: 130, alignment: .leading) }
                List(selection: Binding<String?> { plugin?.id } set: { chosen = $0 ?? chosen }) {
                    ForEach(AppModel.Group.allCases, id: \.self) { group in
                        let members = model.plugins.filter { model.group(of: $0) == group }
                        if !members.isEmpty { Section { ForEach(members) { row($0).tag($0.id) } } header: { Text(group.rawValue).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tone(Design.text1)) } }
                    }
                }.plainRows()
            }
        }
        .frame(minWidth: MainView.least.width - Design.sidePanel, maxWidth: .infinity, minHeight: MainView.least.height, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width - $0.safeAreaInsets.leading - $0.safeAreaInsets.trailing < 560 } action: { isNarrow = $0 }
        .inspector(isPresented: $showsPanel) {
            Group { if let plugin { detail(plugin).id(plugin.id) } else { Color(Design.panel) } }.frame(minWidth: 340, maxWidth: .infinity).inspectorColumnWidth(min: 340, ideal: Design.sidePanel, max: 460)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.choose)) { chosen = $0.object as? String ?? chosen }
        #endif
        .softkeyLook().background(Color(Design.bg))
        .navigationTitle(Area.plugins.title)
        .navigationSubtitle("\(model.plugins.filter(model.isOn).count) on")
        .toolbar {
            ToolbarItem { Button("Reload", systemImage: "arrow.clockwise") { model.loadPlugins() }.help("Look for plugins again") }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Menu("Add Plugin", systemImage: "plus") {
                    Button("From a Folder…") { choosing = true }
                    Button("From a Link…") { linking = true }
                }.help("Add a plugin")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem { Button("Inspector", systemImage: "sidebar.trailing") { showsPanel.toggle() }.help("Show or hide the plugin’s settings") }
        }
        .sheet(isPresented: $linking) { AddFromLink { chosen = $0 } }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get()
                let access = folder.startAccessingSecurityScopedResource()
                defer { if access { folder.stopAccessingSecurityScopedResource() } }
                chosen = try model.install(from: folder)
            } catch { problem = error.localizedDescription }
        }
        .alert("That plugin could not be added", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("Close") {} } message: { Text(problem ?? "") }
    }

    private func row(_ plugin: Plugin) -> some View {
        let health = model.health(of: plugin)
        return HStack(spacing: Design.gap2) {
            HStack(spacing: Design.gap2) {
                Circle().fill(Color(health.ring.tone)).frame(width: 6, height: 6)
                Image(systemName: plugin.manifest.symbol ?? "puzzlepiece.extension").font(.system(size: 14, weight: .light)).rowInk(Design.text3).frame(width: 20)
                Text(plugin.manifest.name).rowInk(Design.text1)
            }.frame(minWidth: 176, maxWidth: isNarrow ? .infinity : 176, alignment: .leading)
            if !isNarrow { Text(plugin.manifest.summary).rowInk(plugin.status == .off ? Design.text3 : Design.text2).frame(maxWidth: .infinity, alignment: .leading) }
            Text(health.words).rowInk(health.text).frame(width: 130, alignment: .leading)
        }.lineLimit(1).listRow().accessibilityElement(children: .combine)
    }

    private func detail(_ plugin: Plugin) -> some View {
        Form {
            Section {
                HStack(spacing: Design.gap3) {
                    Face(symbol: plugin.manifest.symbol ?? "puzzlepiece.extension", ring: model.health(of: plugin).ring)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(plugin.manifest.name).font(.title).foregroundStyle(.tone(Design.text1))
                        Text("Version \(plugin.manifest.version)" + (plugin.manifest.author.map { ", by \($0)" } ?? "")).foregroundStyle(.tone(Design.text3))
                    }
                    Spacer()
                    Toggle("\(plugin.manifest.name) on", isOn: Binding { model.isOn(plugin) } set: { model.setOn(plugin, $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(Design.blue))
                }
                ScrollView(.horizontal) {
                    HStack(spacing: Design.gap2) {
                        ForEach(plugin.manifest.pages, id: \.id) { page in
                            VStack(alignment: .leading, spacing: Design.gap1) {
                                Screen(bitmap: model.bitmap(for: .page(PageID(plugin.id, page.id))), width: 220).clipShape(.rect(cornerRadius: 2))
                                Text(page.name).lineLimit(1).frame(maxWidth: 220, alignment: .leading).font(.label).foregroundStyle(.tone(Design.text3))
                            }
                        }
                    }
                }.scrollIndicators(.never)
            }
            PluginSettings(plugin: plugin, title: "Settings")
            PluginAccess(manifest: plugin.manifest, isInside: plugin.inside != nil)
            if let link = model.link(of: plugin) { Section { LabeledContent("Came from") { Text(link).textSelection(.enabled) } } }
            if !plugin.log.isEmpty {
                Section("Messages") { Text(plugin.log.suffix(12).joined(separator: "\n")).font(.code).textSelection(.enabled) }
            }
            Section {
                HStack {
                    if plugin.inside == nil { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([plugin.folder]) } }
                    Button("Restart") { model.restart(plugin) }.disabled(!model.isOn(plugin))
                    Spacer()
                    if model.group(of: plugin) == .added { Button("Remove…", role: .destructive) { removing = true } }
                }
            }
        }
        .formStyle(CardForm(isSide: true))
        .confirmationDialog("Remove \(plugin.manifest.name)?", isPresented: $removing) {
            Button("Move to Trash", role: .destructive) { model.remove(plugin) }
        } message: { Text("Its pages leave the dial pad at once, and its settings and saved passwords are deleted. The plugin itself goes to the Trash.") }
    }
}

/// What a plugin can get at. Shown before one is added from a link, and afterwards.
struct PluginAccess: View {
    let manifest: Manifest
    var isInside = false
    var body: some View {
        Section {
            ForEach(manifest.uses ?? ["It has not said"], id: \.self) { Text($0) }
        } header: { Text("What it says it uses") } footer: {
            if isInside { Text("This is part of Softkey. It only reads your calendars, but macOS has no smaller choice than full access.") }
            else if manifest.script == nil { Text("This plugin is a program with the same access to your Mac as any other app. This list is its own word, so only turn on plugins you trust.") }
        }
        if !isInside { Section {
            ForEach(manifest.places.map { $0.isEmpty ? ["Nowhere"] : $0 } ?? ["Anywhere"], id: \.self) { Text($0) }
        } header: { Text("Where it can connect") } footer: {
            Text(manifest.script == nil ? "Softkey can’t hold a program to a list of places."
                 : "Softkey holds this plugin to these places. It can’t see your files or other apps, only its own settings.")
        } }
    }
}

struct MakeView: View {
    @Environment(AppModel.self) private var model
    @Local private var made: String?
    private let sample = """
    on('refresh', page => show(page, {
      big: 'Hello',
      lines: ['From my first plugin'],
      keys: ['Wave']
    }))

    on('key', (key, page) => {
      if (key === 'soft2') show(page, { big: 'Hello back' })
    })
    """

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Design.gap2) {
                VStack(alignment: .leading, spacing: Design.gap4) {
                    VStack(alignment: .leading, spacing: 0) {
                        CardHeading("How it works")
                        Text("A plugin is a folder with two files: one that says what it is, and a short script.")
                    }
                    step("curlybraces", "Write it in JavaScript", "It’s told when to refresh and which keys were pressed, and says what to show. There’s nothing to install. A program in any other language works too.")
                    step("rectangle.3.group", "Say what to show, not how", "Give a title, a big number, bars or tiles. The app lays them out to suit the screen.")
                    step("network", "List where it connects", "A script can only reach the hosts you list, so people can see what they’re agreeing to.")
                    step("lock", "Leave private things out", "Ask for addresses and keys as settings. The app keeps them, so your plugin is safe to share.")
                    HStack(spacing: Design.gap2) {
                        Button("Make a plugin") { create() }.buttonStyle(Main())
                        Button("Open the plugins folder") { openFolder() }.buttonStyle(Plain())
                    }
                    if let made { Text(made).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: 420, alignment: .leading).card()
                VStack(alignment: .leading, spacing: Design.gap2) {
                    VStack(alignment: .leading, spacing: Design.gap2) {
                        CardHeading("What it shows")
                        Screen(bitmap: PageRenderer.draw(PageContent(big: "Hello", lines: ["From my first plugin"]), softKeys: ["Back", "Wave", "", ""]), width: 320).clipShape(.rect(cornerRadius: 2))
                    }.frame(maxWidth: .infinity, alignment: .leading).card()
                    VStack(alignment: .leading, spacing: Design.gap2) {
                        CardHeading("The whole script")
                        Text(sample).font(.code).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .padding(Design.gap3).frame(maxWidth: .infinity, alignment: .leading).background(Color(Design.soft), in: .rect(cornerRadius: Design.corner))
                    }.card()
                }
            }.padding(Design.gap3)
        }
        .background(Color(Design.bg)).softkeyLook()
        .navigationTitle(Area.make.title).navigationSubtitle("")
    }

    private func step(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Design.gap3) {
            Image(systemName: symbol).font(.system(size: 15, weight: .light)).foregroundStyle(.tone(Design.text3)).frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) { Text(title).foregroundStyle(.tone(Design.text1)); Text(text) }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openFolder() {
        try? FileManager.default.createDirectory(at: AppModel.pluginFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(AppModel.pluginFolder)
    }

    private func create() {
        let files = FileManager.default
        var number = 1
        while files.fileExists(atPath: AppModel.pluginFolder.appending(path: "my-plugin-\(number)").path) { number += 1 }
        let id = "my-plugin-\(number)", folder = AppModel.pluginFolder.appending(path: id)
        let manifest = """
        {
          "id": "\(id)",
          "name": "My plugin \(number)",
          "summary": "Says hello",
          "version": "0.1",
          "symbol": "hand.wave",
          "script": "plugin.js",
          "pages": [{ "id": "hello", "name": "Hello" }],
          "uses": ["Nothing"]
        }

        """
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try manifest.write(to: folder.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
            try (sample + "\n").write(to: folder.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
            model.loadPlugins()
            if let new = model.plugins.first(where: { $0.id == id }) { model.setOn(new, true) }
            made = "My plugin \(number) is working. Change its files, then choose Reload Plugins in the Dial Pad menu."
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { made = error.localizedDescription }
    }
}
