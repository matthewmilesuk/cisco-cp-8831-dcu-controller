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
    var name: String { switch self { case .soft(let i): "Soft key \(i + 1)"; case .number(let n): "More, then \(n)" } }
    var saved: String { switch self { case .soft(let i): "soft\(i + 1)"; case .number(let n): "\(n)" } }
}

private struct Saved: Codable {
    var slots = ["soft1": PageID("clock", "timer"), "soft2": PageID("this-computer", "address"), "soft3": PageID("this-computer", "load"),
                 "1": PageID("clock", "clock"), "2": PageID("clock", "world"), "3": PageID("clock", "stopwatch")]
    var off: Set<String> = []       // built-in plugins you turned off
    var on: Set<String> = []        // other plugins you turned on
    var settings: [String: [String: String]] = [:]
    var contrast = 15
    var extraIDs: [[Int]] = []
    var dimAfter = 15               // minutes, 0 for never
    var clock = AppModel.ClockStyle.system
    var volumeKeys = true
    var muteKey = true
    var checksDaily = false
    var checked = Date.distantPast  // for updates
    var refused: Set<String> = []   // plugins that may not have keys from any page
    var links: [String: String] = [:]   // where plugins came from, if from a link

    init() {}
    /// Anything missing keeps its usual value, so settings survive an update
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws { value = try c.decodeIfPresent(T.self, forKey: key) ?? value }
        try read(.slots, &slots); try read(.off, &off); try read(.on, &on); try read(.settings, &settings)
        try read(.contrast, &contrast); try read(.extraIDs, &extraIDs); try read(.dimAfter, &dimAfter)
        try read(.clock, &clock); try read(.volumeKeys, &volumeKeys); try read(.muteKey, &muteKey)
        try read(.refused, &refused); try read(.links, &links)
        try read(.checksDaily, &checksDaily); try read(.checked, &checked)
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Route: Equatable { case home, more, page(PageID) }
    enum ClockStyle: String, Codable { case system, h24, h12 }
    enum Unit: Equatable { case missing, pretend, real, refused(String) }

    let pad = DialPad()
    let sound = Sound()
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

    #if DEBUG
    /// Design pictures are taken with settings of their own, so yours are left alone
    static let folder = CommandLine.arguments.contains("--snapshots") ? URL.temporaryDirectory.appending(path: "softkey-pictures-\(UUID().uuidString)") : usualFolder
    #else
    static let folder = usualFolder
    #endif
    /// A test copy with another ID has settings of its own too
    private static var usualFolder: URL {
        let id = Bundle.main.bundleIdentifier ?? official
        return URL.applicationSupportDirectory.appending(path: id == official ? "Softkey" : id)
    }
    private static let official = "io.github.matthewmilesuk.softkey"
    static let pluginFolder = folder.appending(path: "Plugins")
    private static let file = folder.appending(path: "settings.json")

    private init() {
        if let data = try? Data(contentsOf: Self.file), let old = try? JSONDecoder().decode(Saved.self, from: data) { saved = old }
        Plugin.storeFolder = Self.folder.appending(path: "Store")
        pad.look.contrast = saved.contrast
        pad.onPress = { [weak self] in self?.pressed($0) }
        pad.onDisconnect = { [weak self] _ in self?.unit = .missing; self?.findUnit() }
        watcher = USBWatcher { [weak self] in self?.findUnit() }
        watchTheMac()
        loadPlugins()
        findUnit()
        showMic()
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
            wake()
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

    // MARK: Light, sleep and lock

    /// What you chose. The light itself may be off for another reason.
    private(set) var wantsBacklight = true
    private(set) var isDim = false
    private(set) var isAsleep = false
    private(set) var isLocked = false
    @ObservationIgnored private var lastUse = Date()

    var dimAfter: Int { get { _ = savedVersion; return saved.dimAfter } set { saved.dimAfter = newValue; wake(); save() } }
    var clockStyle: ClockStyle {
        get { _ = savedVersion; return saved.clock }
        set { saved.clock = newValue; save(); if case .page(let page) = route { refresh(page) } }
    }

    func setBacklight(_ on: Bool) {
        wantsBacklight = on
        wake()
    }

    private func setLight() { pad.look.backlight = wantsBacklight && !isDim && !isAsleep && !isLocked }

    private func wake() {
        lastUse = Date()
        isDim = false
        setLight()
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        overlay = nil
        question = nil
        wake()
        redraw()
    }

    func setAsleep(_ asleep: Bool) {
        isAsleep = asleep
        question = nil
        wake()
        redraw()
        // It must go now. Afterwards, send it all again, as the unit may have lost its power.
        if asleep { pad.finish() } else { pad.resend() }
    }

    /// Leave the unit dark and empty, not showing an old page
    func quit() {
        plugins.forEach { $0.stop() }
        pad.look = DialPad.Look()
        pad.look.backlight = false
        pad.finish()
        pad.disconnect()
    }

    private func watchTheMac() {
        func on(_ centre: NotificationCenter, _ name: String, _ act: @escaping @MainActor (AppModel) -> Void) {
            centre.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        on(workspace, NSWorkspace.willSleepNotification.rawValue) { $0.setAsleep(true) }
        on(workspace, NSWorkspace.didWakeNotification.rawValue) { $0.setAsleep(false) }
        on(workspace, NSWorkspace.screensDidSleepNotification.rawValue) { $0.isDim = true; $0.setLight() }
        on(workspace, NSWorkspace.screensDidWakeNotification.rawValue) { $0.wake() }
        on(DistributedNotificationCenter.default(), "com.apple.screenIsLocked") { $0.setLocked(true) }
        on(DistributedNotificationCenter.default(), "com.apple.screenIsUnlocked") { $0.setLocked(false) }
    }

    // MARK: Updates

    let updating = Updating()
    let readings = Readings()
    @ObservationIgnored private var serversAsked = Date.distantPast
    var checksDaily: Bool { get { _ = savedVersion; return saved.checksDaily } set { saved.checksDaily = newValue; save() } }
    func checkForUpdates(quietly: Bool = false) {
        saved.checked = Date()
        save()
        updating.look(quietly: quietly)
    }

    // MARK: Volume and microphone

    var volumeKeys: Bool { get { _ = savedVersion; return saved.volumeKeys } set { saved.volumeKeys = newValue; save() } }
    var muteKey: Bool { get { _ = savedVersion; return saved.muteKey } set { saved.muteKey = newValue; save() } }

    func toggleMic() {
        sound.update()
        let wanted = !sound.isMicMuted
        let worked = sound.setMicMuted(wanted)
        showMic()
        let page = if !sound.hasMic { PageContent(title: "Microphone", big: "None found") }
            else if worked { PageContent(title: "Microphone", big: wanted ? "Mic off" : "Mic on") }
            else { PageContent(title: "Microphone", big: "Can’t change", lines: [wanted ? "It is still on. Mute it in your call instead." : "It is still off."]) }
        flash(page)
    }

    private func showMic() {
        pad.look.light = sound.isMicMuted ? .mute : .off
        redraw()
    }

    private func turn(_ key: Key) {
        func once() {
            sound.update()
            guard sound.volume != nil else { return flash(PageContent(title: "Volume", big: "Fixed", lines: ["This speaker has its own control"])) }
            sound.step(up: key == .volumeUp)
            flash(PageContent(title: "Volume", big: "\(Int(((sound.volume ?? 0) * 100).rounded()))%", bars: [.init(label: "", value: sound.volume ?? 0, text: "")]))
        }
        once()
        turning?.cancel()
        turning = Task {
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled, pad.held.contains(key) { once(); try? await Task.sleep(for: .milliseconds(90)) }
        }
    }
    @ObservationIgnored private var turning: Task<Void, Never>?

    /// Shown over the page for a moment
    @ObservationIgnored private var overlay: Bitmap?
    @ObservationIgnored private var overlayEnds: Task<Void, Never>?
    private func flash(_ page: PageContent) {
        overlay = PageRenderer.draw(page, softKeys: [])
        redraw()
        overlayEnds?.cancel()
        overlayEnds = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            overlay = nil
            redraw()
        }
    }

    // MARK: Plugins

    func loadPlugins() {
        plugins.forEach { $0.stop() }
        plugins = []
        problems = []
        question = nil
        let own = Bundle.main.resourceURL?.appending(path: "Plugins")
        let extras = Bundle.main.resourceURL?.appending(path: "Extras")
        for (folder, isBuiltIn) in [(own, true), (extras, false), (Self.pluginFolder, false)] {
            guard let folder, let inside = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for item in inside.sorted(by: { $0.path < $1.path }) where item.hasDirectoryPath { add(item, isBuiltIn: isBuiltIn) }
            if folder == extras { add(Plugin(CalendarPlugin.manifest, inside: CalendarPlugin(source: calendars))) }
        }
        redraw()
    }

    #if DEBUG
    /// Design pictures never go near your real calendars
    @ObservationIgnored let calendars: any CalendarSource = CommandLine.arguments.contains("--snapshots") ? PretendCalendar.example() : MacCalendars()
    #else
    @ObservationIgnored let calendars: any CalendarSource = MacCalendars()
    #endif

    private func add(_ folder: URL, isBuiltIn: Bool) {
        do { add(try Plugin(folder: folder, isBuiltIn: isBuiltIn)) } catch { problems.append("\(folder.lastPathComponent): \(error.localizedDescription)") }
    }

    private func add(_ plugin: Plugin) {
        guard !plugins.contains(where: { $0.id == plugin.id }) else { return problems.append("\(plugin.folder.lastPathComponent): another plugin already uses this id") }
        plugin.onUpdate = { [weak self, id = plugin.id] page in
            guard let self else { return }
            if id == "servers", let tiles = self.plugin(of: PageID(id, page))?.pages[page]?.tiles { readings.add(servers: tiles) }
            guard route == .page(PageID(id, page)) else { return }
            if question != nil { checkQuestion() } else { redraw() }
        }
        plugin.onAlert = { [weak self, weak plugin] sound in
            if let self, let plugin, let text = plugin.alert, let answering, answering.plugin === plugin, Date() < answering.until {
                // What the key did, such as the new volume. Shown over any page for a moment, then gone.
                plugin.clearAlert()
                return flash(PageContent(title: plugin.manifest.name, big: text))
            }
            if plugin?.alert != nil { self?.wake() }        // but not when it goes away
            if sound { NSSound(named: "Glass")?.play() }
            self?.redraw()
        }
        plugin.onHome = { [weak self, id = plugin.id] in if case .page(let page) = self?.route, page.plugin == id { self?.go(.home) } }
        plugins.append(plugin)
        if isOn(plugin) { plugin.start(settings: settings(for: plugin)) }
    }

    enum Group: String, CaseIterable { case basic = "Basics", optional = "Optional", added = "Added by you" }
    func group(of plugin: Plugin) -> Group {
        plugin.isBuiltIn ? .basic : plugin.folder.path.hasPrefix(Self.pluginFolder.path) ? .added : .optional
    }

    func isOn(_ plugin: Plugin) -> Bool { _ = savedVersion; return plugin.isBuiltIn ? !saved.off.contains(plugin.id) : saved.on.contains(plugin.id) }

    func setOn(_ plugin: Plugin, _ on: Bool) {
        if on {
            saved.off.remove(plugin.id)
            if !plugin.isBuiltIn { saved.on.insert(plugin.id) }
            // Give it a number key if one is free, so it can be opened straight away
            if let first = plugin.manifest.pages.first, !saved.slots.values.contains(where: { $0.plugin == plugin.id }),
               let free = (1...9).first(where: { saved.slots["\($0)"] == nil }) { saved.slots["\(free)"] = PageID(plugin.id, first.id) }
        } else {
            saved.on.remove(plugin.id)
            if plugin.isBuiltIn { saved.off.insert(plugin.id) }
        }
        if on { plugin.start(settings: settings(for: plugin)) } else { plugin.stop() }
        checkQuestion()
        save()
    }

    func link(of plugin: Plugin) -> String? { _ = savedVersion; return saved.links[plugin.id] }

    /// Whether it may have the keys it wants from any page
    func mayUseKeys(_ plugin: Plugin) -> Bool { _ = savedVersion; return !saved.refused.contains(plugin.id) }
    func setMayUseKeys(_ plugin: Plugin, _ may: Bool) {
        if may { saved.refused.remove(plugin.id) } else { saved.refused.insert(plugin.id) }
        save()
    }
    /// The plugin that gets this key whatever is on screen, if any
    func wanting(_ key: Key) -> Plugin? {
        plugins.first { plugin in
            guard plugin.status == .running, plugin.manifest.wants(key), mayUseKeys(plugin) else { return false }
            guard let needs = plugin.manifest.everywhere?.needs, let setting = plugin.manifest.settings?.first(where: { $0.key == needs }) else { return true }
            return !self.setting(setting, of: plugin).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    /// Who last had a key from any page, and until when an alert is its answer
    @ObservationIgnored private var answering: (plugin: Plugin, until: Date)?

    func restart(_ plugin: Plugin) {
        if isOn(plugin) { plugin.start(settings: settings(for: plugin)) }
        checkQuestion()
    }

    /// Copy a plugin in. Like any that isn't built in, it stays off until you turn it on.
    func install(from source: URL, link: String? = nil) throws -> Plugin.ID {
        let manifest = try Manifest.load(from: source)
        guard !plugins.contains(where: { $0.id == manifest.id }) else { throw Problem("“\(manifest.name)” is already here. Remove it first.") }
        try FileManager.default.createDirectory(at: Self.pluginFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: Self.pluginFolder.appending(path: manifest.id))
        saved.on.remove(manifest.id)
        saved.links[manifest.id] = link
        add(Self.pluginFolder.appending(path: manifest.id), isBuiltIn: false)
        save()
        return manifest.id
    }

    /// To the Trash, so it can be put back
    func remove(_ plugin: Plugin) {
        guard group(of: plugin) == .added else { return }
        plugin.stop()
        try? FileManager.default.trashItem(at: plugin.folder, resultingItemURL: nil)
        plugins.removeAll { $0.id == plugin.id }
        saved.slots = saved.slots.filter { $0.value.plugin != plugin.id }
        plugin.manifest.settings?.filter { $0.kind == .secret }.forEach { Secrets.write(nil, plugin: plugin.id, key: $0.key) }
        saved.settings[plugin.id] = nil
        saved.on.remove(plugin.id)
        saved.refused.remove(plugin.id)
        saved.links[plugin.id] = nil
        if let file = Plugin.storeFile(for: plugin.id) { try? FileManager.default.removeItem(at: file) }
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

    var allPages: [PageID] { plugins.filter(isOn).flatMap { plugin in plugin.manifest.pages.map { PageID(plugin.id, $0.id) } } }
    func plugin(of page: PageID) -> Plugin? { plugins.first { $0.id == page.plugin } }
    func name(of page: PageID) -> String { plugin(of: page)?.manifest.pages.first { $0.id == page.page }?.name ?? "Missing" }
    func page(on slot: Slot) -> PageID? { _ = savedVersion; return saved.slots[slot.saved].flatMap { page in plugin(of: page).map(isOn) == true ? page : nil } }
    func slot(of page: PageID) -> Slot? { Slot.all.first { self.page(on: $0) == page } }

    func put(_ page: PageID, on slot: Slot?) {
        saved.slots = saved.slots.filter { $0.value != page }
        if let slot { saved.slots[slot.saved] = page }
        save()
    }

    func go(_ new: Route) {
        wake()
        overlay = nil
        question = nil
        route = new
        testPattern = nil
        picture = nil
        if case .page(let page) = new { refresh(page) }
        redraw()
    }

    private func pressed(_ key: Key) {
        // Volume and mute work straight away, even in the dark or while the Mac is locked
        if let plugin = wanting(key) {
            wake()
            guard question?.plugin !== plugin else { return }
            answering = (plugin, Date().addingTimeInterval(2))
            return plugin.press(key.rawValue, on: nil)
        }
        if key == .mute, muteKey { wake(); return toggleMic() }
        if key == .volumeUp || key == .volumeDown, volumeKeys { wake(); return turn(key) }
        guard !isAsleep, !isLocked else { return }
        let wasDark = isDim
        wake()
        if wasDark { return }           // the first press only lights it, so nothing is pressed blind
        if key == .ok { return go(.home) }
        if question != nil {
            question?.answer(key)
            return checkQuestion()
        }
        switch route {
        case .home:
            if key == .soft4 { go(.more) } else if let i = key.softIndex, let page = page(on: .soft(i)) { go(.page(page)) }
        case .more:
            if key == .soft1 { go(.home) } else if let n = key.digit, n > 0, let page = page(on: .number(n)) { go(.page(page)) }
        case .page(let page):
            if key == .soft1 { return go(.home) }
            guard let plugin = plugin(of: page) else { return }
            question = Question(plugin: plugin, page: page.page, key: key.rawValue)
            if question == nil { plugin.press(key.rawValue, on: page.page) } else { redraw() }
        }
    }

    /// A key waiting for its code to be typed
    @ObservationIgnored private(set) var question: Question?
    private func checkQuestion() {
        guard question != nil else { return }
        question?.check()
        if question?.state == .over { question = nil }
        redraw()
    }

    private func tick() {
        if !isAsleep { readings.tick() }
        // So there is a history to show, whichever page is on the dial pad
        if !isAsleep, abs(Date().timeIntervalSince(serversAsked)) > 30, let servers = plugins.first(where: { $0.id == "servers" && $0.status == .running }) {
            serversAsked = Date()
            servers.refresh("all")
        }
        if saved.checksDaily, abs(Date().timeIntervalSince(saved.checked)) > 86400 { checkForUpdates(quietly: true) }
        checkQuestion()
        if case .page(let page) = route, let every = plugin(of: page)?.manifest.pages.first(where: { $0.id == page.page })?.refresh,
           Date().timeIntervalSince(refreshed[page] ?? .distantPast) >= max(every, 1) - 0.2 { refresh(page) }
        let wasMuted = sound.isMicMuted
        sound.update()
        if sound.isMicMuted != wasMuted { showMic() }
        if dimAfter > 0, !isDim, Date().timeIntervalSince(lastUse) > Double(dimAfter * 60) { isDim = true; setLight() }
        if route == .home || isLocked { redraw() }
    }

    private func refresh(_ page: PageID) {
        refreshed[page] = Date()
        guard let plugin = plugin(of: page) else { return }
        plugin.hours = uses24Hours ? "24" : "12"
        plugin.refresh(page.page)
    }

    // MARK: Drawing

    private func redraw() {
        pad.look.screen = if isAsleep { Bitmap() }
            else if isLocked { PageRenderer.home(time: time, date: date, note: nil, alert: false, softKeys: []) }
            else { overlay ?? question?.picture() ?? picture ?? testPattern?.bitmap ?? bitmap(for: route) }
    }

    /// What needs saying on the home page, most urgent first
    var notes: [String] {
        plugins.compactMap(\.alert) + (sound.isMicMuted ? ["Mic off"] : [])
            + plugins.compactMap { if case .stopped = $0.status { "\($0.manifest.name) stopped" } else { nil } }
    }

    private var uses24Hours: Bool {
        switch clockStyle {
        case .h24: true
        case .h12: false
        case .system: DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == false
        }
    }
    private var time: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let hour = parts.hour ?? 0
        return String(format: uses24Hours ? "%02d:%02d" : "%d:%02d", uses24Hours ? hour : (hour + 11) % 12 + 1, parts.minute ?? 0)
    }
    private var date: String { Date().formatted(.dateTime.weekday(.wide).day().month(.wide)) }

    func bitmap(for route: Route) -> Bitmap {
        switch route {
        case .home:
            let notes = notes, note = notes.count > 1 ? "\(notes[0]) +\(notes.count - 1)" : notes.first, keys = (0..<3).map { page(on: .soft($0)).map(name(of:)) ?? "" } + ["More"]
            let time = time, date = date
            return drawn("home", [time, date, note ?? ""] + keys) { PageRenderer.home(time: time, date: date, note: note, alert: true, softKeys: keys) }
        case .more:
            let names = (1...9).map { page(on: .number($0)).map(name(of:)) ?? "" }
            return drawn("more", names) { PageRenderer.draw(PageContent(tiles: names.map { .init(text: $0) }), softKeys: ["Back", "", "", ""]) }
        case .page(let page):
            guard let plugin = plugin(of: page) else { return PageRenderer.draw(PageContent(title: "Missing", lines: ["This plugin has gone"]), softKeys: ["Back"]) }
            guard let content = plugin.pages[page.page] else {
                let text = switch plugin.status { case .off: "Switched off"; case .running: "Loading"; case .stopped(let why): why }, name = name(of: page)
                return drawn(page.rawValue, [name, text]) { PageRenderer.draw(PageContent(title: name, lines: [text]), softKeys: ["Back"]) }
            }
            return drawn(page.rawValue, content) { PageRenderer.draw(content, softKeys: ["Back"] + (content.keys ?? []).prefix(3)) }
        }
    }

    /// The last drawing of each page, as several views show the same one and drawing takes a moment
    @ObservationIgnored private var drawings: [String: (of: AnyHashable, bitmap: Bitmap)] = [:]
    private func drawn(_ place: String, _ what: some Hashable, draw: () -> Bitmap) -> Bitmap {
        if let old = drawings[place], old.of == AnyHashable(what) { return old.bitmap }
        let new = draw()
        drawings[place] = (AnyHashable(what), new)
        return new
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
    case black = "All dark", clear = "All clear", checks = "Checks", edges = "Edges", text = "Text sizes"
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
