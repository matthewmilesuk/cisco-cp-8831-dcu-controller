import AppKit
import DCUKit
import Observation
import Security

/// A page of a plugin, saved as "plugin/page"
struct PageID: Hashable, Codable, RawRepresentable {
    var rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ plugin: String, _ page: String) { rawValue = "\(plugin)/\(page)" }
    var plugin: String { String(rawValue.split(separator: "/", maxSplits: 1).first ?? "") }
    var page: String { String(rawValue.split(separator: "/", maxSplits: 1).last ?? "") }
}

/// The keys a page can sit on. Soft key 4 is always More.
enum Slot: Hashable {
    case soft(Int), number(Int)
    static let all: [Slot] = (0..<3).map { .soft($0) } + (1...9).map { .number($0) }
    var name: String { switch self { case .soft(let i): "Soft Key \(i + 1)"; case .number(let n): "Number \(n)" } }
    var saved: String { switch self { case .soft(let i): "soft\(i + 1)"; case .number(let n): "\(n)" } }
}

private struct Saved: Codable {
    var slots: [String: PageID] = ["soft1": PageID("this-computer", "address"), "soft2": PageID("this-computer", "load")]
    var off: Set<String> = []       // built-in plugins you turned off
    var on: Set<String> = []        // other plugins you turned on
    var settings: [String: [String: String]] = [:]
    var contrast = 15
    var extraIDs: [[Int]] = []
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Route: Equatable { case home, more, page(PageID) }
    enum Unit: Equatable { case missing, pretend, real, refused(String) }

    let pad = DialPad()
    private(set) var plugins: [Plugin] = []
    private(set) var problems: [String] = []
    private(set) var route = Route.home
    private(set) var unit = Unit.missing
    var usesPretend = false { didSet { if usesPretend != oldValue { pad.disconnect(); findUnit() } } }
    var testPattern: TestPattern? { didSet { if testPattern != nil { picture = nil }; redraw() } }
    /// Shown instead of the page until you go somewhere else
    var picture: Bitmap? { didSet { if picture != nil { testPattern = nil }; redraw() } }

    @ObservationIgnored private var saved = Saved()
    private var savedVersion = 0        // so views notice changes to the above
    @ObservationIgnored private var watcher: USBWatcher?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var refreshed: [PageID: Date] = [:]

    static let folder = URL.applicationSupportDirectory.appending(path: "Softkey")
    static let pluginFolder = folder.appending(path: "Plugins")
    private static let file = folder.appending(path: "settings.json")

    private init() {
        if let data = try? Data(contentsOf: Self.file), let old = try? JSONDecoder().decode(Saved.self, from: data) { saved = old }
        pad.look.contrast = saved.contrast
        pad.onPress = { [weak self] in self?.pressed($0) }
        pad.onDisconnect = { [weak self] _ in self?.unit = .missing; self?.findUnit() }
        watcher = USBWatcher { [weak self] in self?.findUnit() }
        loadPlugins()
        findUnit()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        redraw()
    }

    private func save() {
        savedVersion += 1
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(saved).write(to: Self.file, options: .atomic)
        redraw()
    }

    // MARK: The unit

    func findUnit() {
        guard pad.connection == nil else { return }
        if usesPretend {
            pad.connect(SimulatedDCU())
            return unit = .pretend
        }
        do {
            let ids = [USB.knownID] + saved.extraIDs.filter { $0.count == 2 }.map { (vendor: $0[0], product: $0[1]) }
            guard let found = try USB.open(ids: ids) else { return unit = .missing }
            pad.connect(found)
            unit = .real
        } catch { unit = .refused(error.localizedDescription) }
    }

    /// A later version of the unit may have another USB ID
    func treatAsDialPad(_ device: DeviceInfo) {
        saved.extraIDs.append([device.vendorID, device.productID])
        save()
        findUnit()
    }

    func setContrast(_ level: Int) {
        pad.look.contrast = level
        saved.contrast = level
        save()
    }

    // MARK: Plugins

    func loadPlugins() {
        plugins.forEach { $0.stop() }
        plugins = []
        problems = []
        let own = Bundle.main.resourceURL?.appending(path: "Plugins")
        for (folder, isBuiltIn) in [(own, true), (Self.pluginFolder, false)] {
            guard let folder, let inside = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for item in inside.sorted(by: { $0.path < $1.path }) where item.hasDirectoryPath { add(item, isBuiltIn: isBuiltIn) }
        }
        redraw()
    }

    private func add(_ folder: URL, isBuiltIn: Bool) {
        do {
            let plugin = try Plugin(folder: folder, isBuiltIn: isBuiltIn)
            guard !plugins.contains(where: { $0.id == plugin.id }) else { return problems.append("\(folder.lastPathComponent): another plugin already uses this id") }
            plugin.onUpdate = { [weak self, id = plugin.id] page in if self?.route == .page(PageID(id, page)) { self?.redraw() } }
            plugin.onHome = { [weak self, id = plugin.id] in if case .page(let page) = self?.route, page.plugin == id { self?.go(.home) } }
            plugins.append(plugin)
            if isOn(plugin) { plugin.start(settings: settings(for: plugin)) }
        } catch { problems.append("\(folder.lastPathComponent): \(error.localizedDescription)") }
    }

    func isOn(_ plugin: Plugin) -> Bool { _ = savedVersion; return plugin.isBuiltIn ? !saved.off.contains(plugin.id) : saved.on.contains(plugin.id) }

    func setOn(_ plugin: Plugin, _ on: Bool) {
        if on {
            saved.off.remove(plugin.id)
            if !plugin.isBuiltIn { saved.on.insert(plugin.id) }
        } else {
            saved.on.remove(plugin.id)
            if plugin.isBuiltIn { saved.off.insert(plugin.id) }
        }
        if on { plugin.start(settings: settings(for: plugin)) } else { plugin.stop() }
        save()
    }

    func restart(_ plugin: Plugin) { if isOn(plugin) { plugin.start(settings: settings(for: plugin)) } }

    /// Copy a plugin in. Like any that isn't built in, it stays off until you turn it on.
    func install(from source: URL) throws -> Plugin.ID {
        let manifest = try Manifest.load(from: source)
        guard !plugins.contains(where: { $0.id == manifest.id }) else { throw Problem("“\(manifest.name)” is already here. Remove it first.") }
        try FileManager.default.createDirectory(at: Self.pluginFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: Self.pluginFolder.appending(path: manifest.id))
        add(Self.pluginFolder.appending(path: manifest.id), isBuiltIn: false)
        save()
        return manifest.id
    }

    /// To the Trash, so it can be put back
    func remove(_ plugin: Plugin) {
        guard !plugin.isBuiltIn else { return }
        plugin.stop()
        try? FileManager.default.trashItem(at: plugin.folder, resultingItemURL: nil)
        plugins.removeAll { $0.id == plugin.id }
        saved.slots = saved.slots.filter { $0.value.plugin != plugin.id }
        plugin.manifest.settings?.filter { $0.kind == .secret }.forEach { Secrets.write(nil, plugin: plugin.id, key: $0.key) }
        saved.settings[plugin.id] = nil
        saved.on.remove(plugin.id)
        save()
    }

    func setting(_ setting: Manifest.Setting, of plugin: Plugin) -> String {
        _ = savedVersion
        if setting.kind == .secret { return Secrets.read(plugin: plugin.id, key: setting.key) ?? "" }
        return saved.settings[plugin.id]?[setting.key] ?? setting.initial ?? ""
    }

    func change(_ setting: Manifest.Setting, of plugin: Plugin, to value: String) {
        if setting.kind == .secret { Secrets.write(value, plugin: plugin.id, key: setting.key) } else { saved.settings[plugin.id, default: [:]][setting.key] = value }
        save()
        restart(plugin)
    }

    private func settings(for plugin: Plugin) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (plugin.manifest.settings ?? []).map { ($0.key, setting($0, of: plugin)) })
    }

    // MARK: Pages and keys

    var allPages: [PageID] { plugins.flatMap { plugin in plugin.manifest.pages.map { PageID(plugin.id, $0.id) } } }
    func plugin(of page: PageID) -> Plugin? { plugins.first { $0.id == page.plugin } }
    func name(of page: PageID) -> String { plugin(of: page)?.manifest.pages.first { $0.id == page.page }?.name ?? "Missing" }
    func page(on slot: Slot) -> PageID? { _ = savedVersion; return saved.slots[slot.saved].flatMap { plugin(of: $0) == nil ? nil : $0 } }
    func slot(of page: PageID) -> Slot? { Slot.all.first { self.page(on: $0) == page } }

    func put(_ page: PageID, on slot: Slot?) {
        saved.slots = saved.slots.filter { $0.value != page }
        if let slot { saved.slots[slot.saved] = page }
        save()
    }

    func go(_ new: Route) {
        route = new
        testPattern = nil
        picture = nil
        if case .page(let page) = new { refresh(page) }
        redraw()
    }

    private func pressed(_ key: Key) {
        if key == .ok { return go(.home) }
        switch route {
        case .home:
            if key == .soft4 { go(.more) } else if let i = key.softIndex, let page = page(on: .soft(i)) { go(.page(page)) }
        case .more:
            if key == .soft1 { go(.home) } else if let n = key.digit, n > 0, let page = page(on: .number(n)) { go(.page(page)) }
        case .page(let page):
            if key == .soft1 { go(.home) } else { plugin(of: page)?.press(key.rawValue, on: page.page) }
        }
    }

    private func tick() {
        if case .page(let page) = route, let every = plugin(of: page)?.manifest.pages.first(where: { $0.id == page.page })?.refresh,
           Date().timeIntervalSince(refreshed[page] ?? .distantPast) >= max(every, 1) { refresh(page) }
        if route == .home { redraw() }
    }

    private func refresh(_ page: PageID) {
        refreshed[page] = Date()
        plugin(of: page)?.refresh(page.page)
    }

    // MARK: Drawing

    private func redraw() { pad.look.screen = picture ?? testPattern?.bitmap ?? bitmap(for: route) }

    func bitmap(for route: Route) -> Bitmap {
        switch route {
        case .home:
            let now = Date()
            let stopped = plugins.filter { if case .stopped = $0.status { true } else { false } }
            return PageRenderer.home(time: now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)),
                                     date: now.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                                     note: stopped.isEmpty ? nil : stopped.count == 1 ? "\(stopped[0].manifest.name) stopped" : "\(stopped.count) plugins stopped",
                                     alert: true, softKeys: (0..<3).map { page(on: .soft($0)).map(name(of:)) ?? "" } + ["More"])
        case .more:
            let tiles = (1...9).map { PageContent.Tile(text: page(on: .number($0)).map(name(of:)) ?? "") }
            return PageRenderer.draw(PageContent(tiles: tiles), softKeys: ["Back", "", "", ""])
        case .page(let page):
            guard let plugin = plugin(of: page) else { return PageRenderer.draw(PageContent(title: "Missing", lines: ["This plugin has gone"]), softKeys: ["Back"]) }
            guard let content = plugin.pages[page.page] else {
                let text = switch plugin.status { case .off: "Switched off"; case .running: "Loading"; case .stopped(let why): why }
                return PageRenderer.draw(PageContent(title: name(of: page), lines: [text]), softKeys: ["Back"])
            }
            return PageRenderer.draw(content, softKeys: ["Back"] + (content.keys ?? []).prefix(3))
        }
    }
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// API keys and the like, in the login keychain
enum Secrets {
    private static func query(_ plugin: String, _ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Softkey: \(plugin)", kSecAttrAccount: key]
    }
    static func read(plugin: String, key: String) -> String? {
        var item: CFTypeRef?
        guard SecItemCopyMatching(query(plugin, key).merging([kSecReturnData: true]) { $1 } as CFDictionary, &item) == errSecSuccess else { return nil }
        return (item as? Data).map { String(decoding: $0, as: UTF8.self) }
    }
    static func write(_ value: String?, plugin: String, key: String) {
        SecItemDelete(query(plugin, key) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        SecItemAdd(query(plugin, key).merging([kSecValueData: Data(value.utf8)]) { $1 } as CFDictionary, nil)
    }
}

enum TestPattern: String, CaseIterable, Identifiable {
    case black = "All Dark", clear = "All Clear", checks = "Checks", edges = "Edges", text = "Text Sizes"
    var id: Self { self }
    var bitmap: Bitmap {
        var b = Bitmap()
        let w = Bitmap.width, h = Bitmap.height
        switch self {
        case .clear: break
        case .black: for y in 0..<h { for x in 0..<w { b[x, y] = true } }
        case .checks: for y in 0..<h { for x in 0..<w { b[x, y] = (x < w / 2 ? x + y : x / 8 + y / 8) % 2 == 0 } }
        case .edges:
            // Every edge is different, so a flip or an offset shows
            for x in 0..<w { b[x, 0] = true; b[x, h - 1] = x % 2 == 0 }
            for y in 0..<h { b[0, y] = true; b[w - 1, y] = y % 4 < 2 }
            for i in 0..<30 { for j in 0..<(30 - i) { b[4 + j, 4 + i] = true } }
        case .text:
            return PageRenderer.draw(PageContent(title: "Title, 18 pixels", detail: "Detail, 16", big: "Big text", lines: ["A line of text, 17 pixels", "The quick brown fox, 0123456789"]),
                                     softKeys: ["One", "Two", "Three", "Four"])
        }
        return b
    }
}
