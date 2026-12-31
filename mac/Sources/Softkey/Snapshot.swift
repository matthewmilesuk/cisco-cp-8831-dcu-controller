#if DEBUG
import DCUKit
import SwiftUI

/// Takes pictures of the app's own windows, for checking the design:
///     Softkey --snapshots FOLDER [--dark] [--no-sound]
@MainActor enum Snapshot {
    static let show = Notification.Name("SnapshotShow")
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
            guard let window = found else { print("no window"); exit(1) }
            window.setFrame(NSRect(x: 120, y: 80, width: 1300, height: 800), display: true)
            NSApp.activate()
            window.collectionBehavior.insert(.canJoinAllSpaces)     // a window in another Space can't be pictured
            window.makeKeyAndOrderFront(nil)
            // --no-sound leaves out the checks that change the volume and microphone for a moment
            await check(model, sound: !arguments.contains("--no-sound"))
            for _ in 0..<3 { try? await Task.sleep(for: .seconds(1)) }
            let real = model.readings.trail.latest
            print(real != nil && real!.memory > 0.05 && real!.load >= 0 && model.readings.trail.readings(.live).count > 1 && !model.readings.facts.name.isEmpty ? "ok  " : "FAIL", "real readings arrive", real.map { "\(Say.percent($0.load)) \(Say.percent($0.memory)) \(Say.rate($0.down))" } ?? "")
            // These pictures go on the web, so from here the readings are made up
            model.readings.pretend()
            // These pictures go on the web, so leave out this Mac's address
            if let own = model.plugins.first(where: { $0.id == "this-computer" }) { model.setOn(own, false) }
            let ending = dark ? "-dark" : ""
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
                let panel = NSWindow(contentViewController: NSHostingController(rootView: Form { PluginSettings(plugin: plugin, title: "Settings"); PluginAccess(manifest: plugin.manifest, isInside: true) }.formStyle(PanelForm()).frame(width: 520, height: 520).environment(model)))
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
            try? #"{"id":"rooms","name":"Rooms","summary":"Warmth and lights, room by room","version":"1.2","author":"Someone","symbol":"house","script":"plugin.js","hosts":["api.example.com","setting:address"],"everywhere":["volumeUp","volumeDown"],"pages":[{"id":"p","name":"Rooms"}],"settings":[{"key":"address","label":"Server Address","kind":"text"}],"uses":["Your server, over the network"]}"#.write(to: waiting.appending(path: "plugin.json"), atomically: true, encoding: .utf8)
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
