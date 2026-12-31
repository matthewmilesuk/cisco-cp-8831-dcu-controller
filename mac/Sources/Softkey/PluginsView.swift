import DCUKit
import SwiftUI
import UniformTypeIdentifiers

struct PluginsView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("plugin") private var chosen = ""
    @Local private var choosing = false
    @Local private var linking = false
    @Local private var removing = false
    @Local private var problem: String?

    private var plugin: Plugin? { model.plugins.first { $0.id == chosen } ?? model.plugins.first }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding<String?> { plugin?.id } set: { chosen = $0 ?? chosen }) {
                ForEach(AppModel.Group.allCases, id: \.self) { group in
                    let members = model.plugins.filter { model.group(of: $0) == group }
                    if !members.isEmpty {
                        Section(group.rawValue) {
                        ForEach(members) { plugin in
                            let health = model.health(of: plugin)
                            HStack(spacing: 11) {
                                Face(symbol: plugin.manifest.symbol ?? "puzzlepiece.extension", ring: health.ring, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(plugin.manifest.name)
                                    Text(plugin.manifest.summary).font(.small).foregroundStyle(Look.quiet).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if plugin.status != .running { Text(health.words).font(.small).foregroundStyle(health.text) }
                            }.padding(.vertical, 6).tag(plugin.id)
                        }
                        }
                    }
                }
                if !model.problems.isEmpty { Section("Could Not Be Loaded") { ForEach(model.problems, id: \.self) { Text($0).font(.callout).foregroundStyle(Look.quiet) } } }
            }
            .listStyle(.inset).scrollContentBackground(.hidden).background(Look.page).frame(width: 290)
            Divider()
            if let plugin { detail(plugin).id(plugin.id) } else {
                ContentUnavailableView("No Plugins", systemImage: "puzzlepiece.extension", description: Text("Add one with the plus button.")).frame(maxWidth: .infinity)
            }
        }
        .softkeyLook().background(Look.page)
        .navigationTitle("Plugins")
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
        .alert("That plugin could not be added", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {} message: { Text(problem ?? "") }
    }

    private func detail(_ plugin: Plugin) -> some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Face(symbol: plugin.manifest.symbol ?? "puzzlepiece.extension", ring: model.health(of: plugin).ring, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.manifest.name).font(.system(size: 17, weight: .semibold))
                        Text("Version \(plugin.manifest.version)" + (plugin.manifest.author.map { ", by \($0)" } ?? "")).foregroundStyle(Look.quiet)
                    }
                    Spacer()
                    Toggle("On", isOn: Binding { model.isOn(plugin) } set: { model.setOn(plugin, $0) }).labelsHidden().toggleStyle(.switch)
                }.padding(.vertical, 6)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(plugin.manifest.pages, id: \.id) { page in
                            VStack(spacing: 8) {
                                Screen(bitmap: model.bitmap(for: .page(PageID(plugin.id, page.id))), width: 264).clipShape(.rect(cornerRadius: 4))
                                Text(page.name).font(.small).foregroundStyle(Look.quiet)
                            }
                        }
                    }.padding(.vertical, 10).padding(.horizontal, 6)
                }.scrollIndicators(.never)
            }
            PluginSettings(plugin: plugin, title: "Settings")
            PluginAccess(manifest: plugin.manifest, isInside: plugin.inside != nil)
            if let link = model.link(of: plugin) { Section { LabeledContent("Came From") { Text(link).textSelection(.enabled) } } }
            if !plugin.log.isEmpty {
                Section("Messages") { Text(plugin.log.suffix(12).joined(separator: "\n")).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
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
        .formStyle(PanelForm())
        .confirmationDialog("Remove “\(plugin.manifest.name)”?", isPresented: $removing) {
            Button("Move to Trash", role: .destructive) { model.remove(plugin) }
        } message: { Text("Its settings and any saved keys are deleted. The plugin itself goes to the Trash.") }
    }
}

/// What a plugin can get at. Shown before one is added from a link, and afterwards.
struct PluginAccess: View {
    let manifest: Manifest
    var isInside = false
    var body: some View {
        Section {
            ForEach(manifest.uses ?? ["It has not said"], id: \.self) { Text($0) }
        } header: { Text("What It Says It Uses") } footer: {
            if isInside { Text("This is part of Softkey. It only reads your calendars, but macOS has no smaller choice than full access.") }
            else if manifest.script == nil { Text("This plugin is a program with the same access to your Mac as any other app. This list is its own word, so only turn on plugins you trust.") }
        }
        if !isInside { Section {
            ForEach(manifest.places.map { $0.isEmpty ? ["Nowhere"] : $0 } ?? ["Anywhere"], id: \.self) { Text($0) }
        } header: { Text("Where It Can Connect") } footer: {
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
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    PanelHeading("How It Works").padding(.bottom, 4)
                    Text("A plugin is a folder with two files: one that says what it is, and a short script.").foregroundStyle(Look.quiet).padding(.bottom, 12)
                    step("curlybraces", "Write it in JavaScript", "It’s told when to refresh and which keys were pressed, and says what to show. There’s nothing to install. A program in any other language works too.")
                    step("rectangle.3.group", "Say what to show, not how", "Give a title, a big number, bars or tiles. The app lays them out to suit the screen.")
                    step("network", "List where it connects", "A script can only reach the hosts you list, so people can see what they’re agreeing to.")
                    step("lock", "Leave private things out", "Ask for addresses and keys as settings. The app keeps them, so your plugin is safe to share.")
                    Hairline().padding(.bottom, 12)
                    HStack {
                        Button("New Plugin") { create() }.buttonStyle(Filled())
                        Button("Open Plugins Folder") { openFolder() }.buttonStyle(Outlined())
                    }
                    if let made { Text(made).foregroundStyle(Look.quiet).padding(.top, 10) }
                }.frame(maxWidth: 420, alignment: .leading).panel()
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 10) {
                        PanelHeading("What It Shows")
                        Screen(bitmap: PageRenderer.draw(PageContent(big: "Hello", lines: ["From my first plugin"]), softKeys: ["Back", "Wave", "", ""]), width: 396).clipShape(.rect(cornerRadius: 4))
                    }.frame(maxWidth: .infinity, alignment: .leading).panel()
                    VStack(alignment: .leading, spacing: 10) {
                        PanelHeading("The Whole Script")
                        Text(sample).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Look.bar, in: .rect(cornerRadius: 4))
                    }.panel()
                }
            }.padding(12)
        }
        .background(Look.page).softkeyLook()
        .navigationTitle("Make a Plugin").navigationSubtitle("")
    }

    private func step(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Face(symbol: symbol, size: 36)
            VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(text).foregroundStyle(Look.quiet) }.fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 14)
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
          "name": "My Plugin \(number)",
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
            made = "My Plugin \(number) is running. Change its files, then choose Reload Plugins."
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch { made = error.localizedDescription }
    }
}
