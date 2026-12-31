#if DEBUG
import DCUKit
import SwiftUI

/// Takes pictures of the app's own windows, for checking the design:
///     Softkey --snapshots FOLDER [--dark] [--no-sound]
@MainActor enum Snapshot {
    static let show = Notification.Name("SnapshotShow")
    static let choose = Notification.Name("SnapshotChoose")
    static let settings = Notification.Name("SnapshotSettings")

    static func takeIfAsked() {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--snapshots"), arguments.count > i + 1 else { return }
        let folder = URL(filePath: arguments[i + 1]), dark = arguments.contains("--dark")
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        Task {
            let model = AppModel.shared
            model.usesPretend = true
            var found: NSWindow?
            for _ in 0..<40 where found == nil {
                try? await Task.sleep(for: .milliseconds(250))
                found = NSApp.windows.first { $0.canBecomeMain && $0.isVisible }
            }
            setvbuf(stdout, nil, _IONBF, 0)
            guard let window = found else { print("no window"); exit(1) }
            window.setFrame(NSRect(x: 120, y: 80, width: 1300, height: 800), display: true)
            NSApp.activate()
            window.collectionBehavior.insert(.canJoinAllSpaces)     // a window in another Space can't be pictured
            window.makeKeyAndOrderFront(nil)
            // --no-sound leaves out the checks that change the volume and microphone for a moment
            let ending = dark ? "-dark" : ""
            if arguments.contains("--states") { model.readings.pretend(); await resize(window); await keyboard(model, window, folder, ending); await states(model, window, folder, ending); model.quit(); try? FileManager.default.removeItem(at: AppModel.folder); exit(0) }
            await check(model, sound: !arguments.contains("--no-sound"))
            for _ in 0..<3 { try? await Task.sleep(for: .seconds(1)) }
            let real = model.readings.trail.latest
            print(real != nil && real!.memory > 0.05 && real!.load >= 0 && model.readings.trail.readings(.live).count > 1 && !model.readings.facts.name.isEmpty ? "ok  " : "FAIL", "real readings arrive", real.map { "\(Say.percent($0.load)) \(Say.percent($0.memory)) \(Say.rate($0.down))" } ?? "")
            // These pictures go on the web, so from here the readings are made up
            model.readings.pretend()
            // These pictures go on the web, so leave out this Mac's address
            if let own = model.plugins.first(where: { $0.id == "this-computer" }) { model.setOn(own, false) }
            for area in Area.allCases {
                NotificationCenter.default.post(name: show, object: area)
                if area == .pages { model.go(.page(PageID("clock", "timer"))); for key in [Key.one, .five, .three, .zero] { model.pad.press(key); try? await Task.sleep(for: .milliseconds(150)) } }
                if area == .hardware { model.go(.home); for key in [Key.soft1, .soft2, .ok, .soft1] { model.pad.press(key); try? await Task.sleep(for: .milliseconds(150)) } }
                try? await Task.sleep(for: .seconds(2.5))
                capture(window, to: folder.appending(path: "\(area)\(ending).png"))
            }
            if let servers = model.plugins.first(where: { $0.id == "servers" }), let list = servers.manifest.settings?.first {
                model.setOn(servers, true)
                model.change(list, of: servers, to: "Router = 127.0.0.1\nNAS = localhost\nPlex = 127.0.0.1:9\nPrinter = 127.0.0.1")
                NotificationCenter.default.post(name: show, object: Area.pages)
                try? await Task.sleep(for: .seconds(5))
                model.go(.page(PageID("servers", "all")))
                try? await Task.sleep(for: .seconds(2))
                capture(window, to: folder.appending(path: "servers\(ending).png"))
            }
            if let plugin = model.plugins.first(where: { $0.id == "calendar" }), model.calendars is PretendCalendar {
                print((model.calendars as? PretendCalendar)?.looks == 0 ? "ok  " : "FAIL", "calendars are left alone until it is turned on")
                model.setOn(plugin, true)
                model.go(.page(PageID("calendar", "next")))
                try? await Task.sleep(for: .seconds(2))
                capture(window, to: folder.appending(path: "calendar\(ending).png"))
                await pressAll(model, [.soft3])
                print(plugin.pages["next"]?.big == "Call the plumber" ? "ok  " : "FAIL", "Later goes to the one after")
                model.setLocked(true); try? await Task.sleep(for: .milliseconds(300))
                let locked = (model.pad.connection as? SimulatedDCU)?.current.glass
                model.setLocked(false)
                print(locked != nil && locked != model.pad.look.screen ? "ok  " : "FAIL", "locked: the calendar is hidden")
                let panel = NSWindow(contentViewController: NSHostingController(rootView: Form { PluginSettings(plugin: plugin, title: "Settings"); PluginAccess(manifest: plugin.manifest, isInside: true) }.formStyle(CardForm(isSide: true)).frame(width: 400, height: 560).environment(model)))
                panel.isReleasedWhenClosed = false
                panel.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                capture(panel, to: folder.appending(path: "calendar-settings\(ending).png"))
                (model.calendars as? PretendCalendar)?.answer(.refused)
                try? await Task.sleep(for: .seconds(1.5))
                capture(panel, to: folder.appending(path: "calendar-refused\(ending).png"))
                panel.close()
                model.setOn(plugin, false)
            }
            NotificationCenter.default.post(name: show, object: Area.overview)
            model.go(.page(PageID("clock", "world")))
            try? await Task.sleep(for: .seconds(2))
            capture(window, to: folder.appending(path: "overview-servers\(ending).png"))
            window.setFrame(NSRect(x: 120, y: 80, width: 1300, height: 1250), display: true)
            try? await Task.sleep(for: .seconds(2))
            capture(window, to: folder.appending(path: "overview-tall\(ending).png"))
            func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
            if let tall = window.contentView.map(scrolls)?.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let page = tall.documentView {
                page.scroll(NSPoint(x: 0, y: page.isFlipped ? page.frame.height : 0))
                try? await Task.sleep(for: .seconds(1))
                capture(window, to: folder.appending(path: "overview-end\(ending).png"))
            }
            window.setFrame(NSRect(x: 120, y: 80, width: 1020, height: 700), display: true)
            try? await Task.sleep(for: .seconds(2))
            capture(window, to: folder.appending(path: "overview-small\(ending).png"))
            window.setFrame(NSRect(x: 120, y: 80, width: 1300, height: 800), display: true)
            NotificationCenter.default.post(name: show, object: Area.pages)
            // A made-up track, as opening Music here would be rude
            let sample = AppModel.pluginFolder.appending(path: "sample")
            try? FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
            try? #"{"id":"sample","name":"Sample","summary":"","version":"1","script":"plugin.js","hosts":["127.0.0.1"],"everywhere":{"keys":["mute","volumeUp"],"needs":"player"},"settings":[{"key":"player","label":"Speaker","kind":"text"}],"pages":[{"id":"p","name":"Now Playing"}]}"#.write(to: sample.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
            try? #"on('refresh', page => show(page, {title: 'Now Playing', detail: 'Music', big: 'Copper Kettle', lines: ['The Pretend Trio', '1:23 of 4:05'], keys: ['Previous', 'Pause', 'Next'], confirm: {9: 'Restart nginx?'}})); on('key', (key, page, {confirmed}) => { const text = page === null ? key : key + confirmed; log(text); alert(text) })"#.write(to: sample.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
            model.loadPlugins()
            if let plugin = model.plugins.first(where: { $0.id == "sample" }) {
                model.setOn(plugin, true)
                print(model.wanting(.mute) == nil ? "ok  " : "FAIL", "it leaves the keys alone until its setting is filled in")
                if let player = plugin.manifest.settings?.first { model.change(player, of: plugin, to: "kitchen") }
                model.go(.page(PageID("sample", "p")))
                try? await Task.sleep(for: .seconds(1.5))
                capture(window, to: folder.appending(path: "music\(ending).png"))
                let wasMuted = model.sound.isMicMuted
                model.pad.press(.mute); try? await Task.sleep(for: .milliseconds(400))
                model.go(.page(PageID("sample", "p"))); await pressAll(model, [.nine])
                let asking = model.question != nil && plugin.log.last == "mute"
                let page = model.plugin(of: PageID("sample", "p"))?.pages["p"].map { PageRenderer.draw($0, softKeys: ["Back"] + ($0.keys ?? [])) }
                let glass = (model.pad.connection as? SimulatedDCU)?.current.glass
                print(glass != nil && glass != page && glass == model.pad.look.screen ? "ok  " : "FAIL", "the question is on the glass")
                try? await Task.sleep(for: .seconds(1.5))
                capture(window, to: folder.appending(path: "confirm\(ending).png"))
                await pressAll(model, (model.question?.code ?? "").compactMap { Key(rawValue: String($0)) })
                print(asking && model.question == nil && plugin.log.last == "9true" ? "ok  " : "FAIL", "a key to confirm needs its code")
                await pressAll(model, [.nine, .two, .volumeUp, .ok])
                print(model.question == nil && model.route == .home && plugin.log.last == "9true" ? "ok  " : "FAIL", "Home drops the question")
                model.pad.press(.mute); try? await Task.sleep(for: .milliseconds(400))
                print(plugin.log.last == "mute" && plugin.alert == nil && model.sound.isMicMuted == wasMuted ? "ok  " : "FAIL", "a script can have the mute key from any page")
                model.setMayUseKeys(plugin, false)
                print(model.mayUseKeys(plugin) ? "FAIL" : "ok  ", "and can be refused it")
            }
            // What you see before adding one from a link. Nothing is fetched.
            let waiting = AppModel.folder.appending(path: "found")
            try? FileManager.default.createDirectory(at: waiting, withIntermediateDirectories: true)
            try? #"{"id":"rooms","name":"Rooms","summary":"Warmth and lights, room by room","version":"1.2","author":"Someone","symbol":"house","script":"plugin.js","hosts":["api.example.com","setting:address"],"everywhere":["volumeUp","volumeDown"],"pages":[{"id":"p","name":"Rooms"}],"settings":[{"key":"address","label":"Server address","kind":"text"}],"uses":["Your server, over the network"]}"#.write(to: waiting.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
            try? "".write(to: waiting.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
            if let manifest = try? Manifest.load(from: waiting) {
                let sheet = NSWindow(contentViewController: NSHostingController(rootView: AddFromLink(found: FoundPlugin(manifest: manifest, folder: waiting, source: "https://github.com/someone/plugins/tree/main/rooms")) { _ in }.environment(model)))
                sheet.isReleasedWhenClosed = false
                sheet.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                capture(sheet, to: folder.appending(path: "link\(ending).png"))
                sheet.close()
            } else { print("FAIL no plugin to show") }
            // Made up. Nothing is looked for.
            model.updating.pretend(.ready(.example))
            let update = NSWindow(contentViewController: NSHostingController(rootView: UpdateView().environment(model)))
            update.title = "Software Update"
            update.isReleasedWhenClosed = false
            update.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))
            capture(update, to: folder.appending(path: "update\(ending).png"))
            update.close()
            model.updating.pretend(.idle)
            NotificationCenter.default.post(name: settings, object: nil)
            try? await Task.sleep(for: .seconds(2))
            if let other = NSApp.windows.first(where: { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }) { capture(other, to: folder.appending(path: "settings\(ending).png")); other.close() } else { print("no settings window") }
            // The menu bar can't be opened from here, so show the same panel in a window
            let panel = NSPanel(contentRect: NSRect(x: 300, y: 300, width: 332, height: 340), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            let glass = NSHostingView(rootView: MenuPanel().environment(model).clipShape(.rect(cornerRadius: 12)))
            panel.contentView = glass
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.setContentSize(glass.fittingSize)
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))
            capture(panel, to: folder.appending(path: "menu\(ending).png"))
            panel.close()
            await resize(window)
            await keyboard(model, window, folder, ending)
            await states(model, window, folder, ending)
            model.quit()
            try? FileManager.default.removeItem(at: AppModel.folder)
            exit(0)
        }
    }

    private static func pressAll(_ model: AppModel, _ keys: [Key]) async {
        for key in keys { model.pad.press(key); try? await Task.sleep(for: .milliseconds(300)) }
    }

    /// Goes through what a person would do, on the pretend unit
    private static func check(_ model: AppModel, sound: Bool) async {
        func expect(_ what: String, _ right: Bool) { print(right ? "ok  " : "FAIL", what) }
        func pause(_ seconds: Double = 0.3) async { try? await Task.sleep(for: .seconds(seconds)) }
        func press(_ key: Key) async { model.pad.press(key); await pause() }
        guard let unit = model.pad.connection as? SimulatedDCU else { return print("FAIL no pretend unit") }
        await pause(1)
        expect("starts on home, lit", model.route == .home && unit.current.backlight)
        expect("basics on, optional off", model.plugins.allSatisfy { model.isOn($0) == (model.group(of: $0) == .basic) } && model.plugins.count == 6)
        expect("optional pages stay out of the way", !model.allPages.contains { $0.plugin == "servers" })
        await press(.soft1); await press(.five); await press(.nine)
        expect("timer opens and takes digits", model.plugin(of: PageID("clock", "timer"))?.pages["timer"]?.big == "0:59")
        await press(.ok); await press(.soft4); await press(.three)
        expect("stopwatch opens from More", model.route == .page(PageID("clock", "stopwatch")))
        await press(.ok)
        model.setLocked(true); await pause()
        let locked = unit.current
        await press(.soft1)
        expect("locked: dark, and keys do nothing", !locked.backlight && model.route == .home)
        model.setLocked(false); await pause()
        expect("unlocked: lit again", unit.current.backlight)
        model.setAsleep(true)
        expect("asleep: blank before it returns", unit.current.glass == Bitmap() && !unit.current.backlight)
        model.setAsleep(false); await pause()
        expect("awake: back again", unit.current.glass != Bitmap() && unit.current.backlight)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil); await pause()
        let dark = !unit.current.backlight
        await press(.soft1)
        expect("dim: first key only lights it", dark && unit.current.backlight && model.route == .home)
        if !sound { print("--   volume and microphone left alone") } else if model.sound.volume != nil, let before = model.sound.speaker {
            model.sound.speaker = (0.25, 1)
            await press(.volumeDown)
            let stillMuted = model.sound.volume == 0
            model.sound.speaker = (0, 0)
            await press(.volumeUp)
            let up = model.sound.volume
            model.sound.speaker = before
            expect("volume keys, and mute is left alone", stillMuted && up == 0.0625 && model.sound.speaker?.level == before.level && model.sound.speaker?.mute == before.mute)
        } else { print("--   this output has no volume") }
        if sound, model.sound.hasMic, !model.sound.isMicMuted, !model.sound.micInUse {
            await press(.mute)
            let muted = model.sound.isMicMuted, light = unit.current.light.lightsMuteKey
            await press(.mute)
            expect("mute key, with its light, and back on", muted && light && !model.sound.isMicMuted && !unit.current.light.lightsMuteKey)
        } else { print("--   mic not tried: none, muted or in use") }
        await pause(1.6)
        for plugin in model.plugins { model.setOn(plugin, false) }
        await pause()
        expect("works with every plugin off", model.allPages.isEmpty && unit.current.glass != Bitmap() && model.page(on: .soft(0)) == nil)
        for plugin in model.plugins where plugin.isBuiltIn { model.setOn(plugin, true) }
        await pause(0.6)
        expect("keys come back with them", model.page(on: .soft(0)) == PageID("clock", "timer"))
        // Goes back and forth between two pages, and waits for each to be on the glass
        for area in [Area.pages, .overview] {
            NotificationCenter.default.post(name: show, object: area)
            await pause(1)
            var all: [Double] = []
            for i in 0..<20 {
                let old = unit.current.glass, start = ContinuousClock.now
                model.pad.press(i % 2 == 0 ? .soft1 : .ok)
                while unit.current.glass == old, ContinuousClock.now - start < .seconds(2) { try? await Task.sleep(for: .milliseconds(2)) }
                all.append((ContinuousClock.now - start) / .seconds(1))
                await pause(0.1)
            }
            await press(.ok)
            all.sort()
            expect("keys are quick on \(area.rawValue): usually \(Int(all[10] * 1000)) ms, at worst \(Int(all[19] * 1000))", all[19] < 0.25)
        }
        expect("no packets the unit did not follow", unit.current.problems.isEmpty)
    }

    private static func states(_ model: AppModel, _ window: NSWindow, _ folder: URL, _ ending: String) async {
        // The states nobody hopes for: a long name everywhere, a plugin that fails, one that can't be read, then nothing at all
        let long = "The very long name of a plugin that somebody was rather too pleased with"
        for (id, text, script) in [("long", #"{"id":"long","name":"\#(long)","summary":"\#(long), which goes on to say a good deal more than it needs to","version":"1","script":"plugin.js","hosts":["a-very-long-host-name-that-goes-on-and-on.example.com"],"settings":[{"key":"a","label":"\#(long)","kind":"text","hint":"\#(long)"}],"pages":[{"id":"p","name":"\#(long)"}]}"#, "on('refresh', p => alert('\(long)'))"),
                                   ("broken", #"{"id":"broken","name":"Broken","summary":"Stops as soon as it starts","version":"1","script":"plugin.js","pages":[{"id":"p","name":"Broken"}]}"#, "throw new Error('no such thing')"), ("unreadable", "{", "")] {
            let place = AppModel.pluginFolder.appending(path: id)
            try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try? text.write(to: place.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
            try? script.write(to: place.appending(path: "plugin.js"), atomically: true, encoding: .utf8)
        }
        model.loadPlugins()
        for plugin in model.plugins where ["long", "broken"].contains(plugin.id) { model.setOn(plugin, true) }
        model.put(PageID("long", "p"), on: .soft(1))
        model.go(.page(PageID("long", "p")))
        window.setFrame(NSRect(x: 120, y: 80, width: 1020, height: 700), display: true)
        try? await Task.sleep(for: .seconds(4))
        for area in [Area.overview, .pages, .plugins] {
            NotificationCenter.default.post(name: show, object: area)
            try? await Task.sleep(for: .seconds(2))
            capture(window, to: folder.appending(path: "long-\(area)\(ending).png"))
        }
        for id in ["long", "broken"] {
            NotificationCenter.default.post(name: choose, object: id)
            try? await Task.sleep(for: .seconds(1.5))
            capture(window, to: folder.appending(path: "failed-\(id)\(ending).png"))
        }
        for plugin in model.plugins { model.setOn(plugin, false) }
        model.go(.home)
        model.readings.pretendNothing()
        for area in [Area.overview, .pages, .plugins] {
            NotificationCenter.default.post(name: show, object: area)
            try? await Task.sleep(for: .seconds(2))
            capture(window, to: folder.appending(path: "empty-\(area)\(ending).png"))
        }
    }

    /// Makes the window narrower and wider on every screen, with the side panel there. The app once stopped here.
    private static func resize(_ window: NSWindow) async {
        var least = 1300.0
        for area in Area.allCases {
            NotificationCenter.default.post(name: show, object: area)
            for width in [1300.0, 1100, 1020, 980, 1300] { window.setFrame(NSRect(x: 120, y: 80, width: width, height: 712), display: true); try? await Task.sleep(for: .milliseconds(500)); least = min(least, window.frame.width) }
        }
        window.setFrame(NSRect(x: 120, y: 80, width: 1300, height: 800), display: true)
        print(least < 1050 ? "ok  " : "FAIL", "every screen can be made narrower: \(Int(least)) points")
    }

    /// Works the lists and menus with keys alone
    private static func keyboard(_ model: AppModel, _ window: NSWindow, _ folder: URL, _ ending: String) async {
        func expect(_ what: String, _ right: Bool) { print(right ? "ok  " : "FAIL", what) }
        func event(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        }
        func lists(_ view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(lists) }
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: show, object: Area.pages)
        model.go(.home)
        try? await Task.sleep(for: .seconds(1))
        let all = window.contentView.map(lists) ?? []
        if let list = all.max(by: { $0.numberOfRows < $1.numberOfRows }), let down = event("\u{f701}", 125, [.function, .numericPad]) {
            window.makeFirstResponder(list)
            var rows: [Int] = []
            for _ in 0..<5 { list.keyDown(with: down); try? await Task.sleep(for: .milliseconds(500)); rows.append(list.selectedRow) }
            expect("the arrow keys go down the list of keys", zip(rows, rows.dropFirst()).allSatisfy { $0 + 1 == $1 } && model.route == .page(PageID("clock", "clock")))
            capture(window, to: folder.appending(path: "keys-chosen\(ending).png"))
        } else { print("FAIL no list") }
        func menu(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) async -> Bool {
            // As the keyboard would make it, without sending it anywhere
            guard let made = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return false }
            made.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
            guard let key = NSEvent(cgEvent: made) else { return false }
            let took = NSApp.mainMenu?.performKeyEquivalent(with: key) ?? false
            try? await Task.sleep(for: .milliseconds(400))
            return took
        }
        var took = await menu("M", 46, [.command, .shift]); expect("⇧⌘M opens More", took && model.route == .more)
        took = await menu("H", 4, [.command, .shift]); expect("⇧⌘H opens Home", took && model.route == .home)
        let lit = model.pad.look.backlight
        took = await menu("b", 11, .command); let changed = model.pad.look.backlight != lit
        _ = await menu("b", 11, .command); expect("⌘B turns the backlight off and on", took && changed && model.pad.look.backlight == lit)
        took = await menu("r", 15, .command); expect("⌘R reloads the plugins", took && !model.plugins.isEmpty)
    }

    private static func capture(_ window: NSWindow, to file: URL) {
        // Apps may picture their own windows without the screen recording permission
        typealias Function = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Function.self)(.null, 8, UInt32(window.windowNumber), 1 << 3)?.takeRetainedValue() else { return print("nothing captured") }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        print(file.lastPathComponent, image.width, image.height)
    }
}
#endif
