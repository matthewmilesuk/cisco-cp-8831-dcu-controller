import DCUKit
import SwiftUI

/// Everything at a glance: the facts in a narrow column, then the dial pad and what goes with it
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    var go: (Area) -> Void
    @SceneStorage("plugin") private var chosenPlugin = ""

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Design.gap2) {
                VStack(spacing: Design.gap2) {
                    FactsCard(go: go)
                    ActionsCard(go: go)
                }.frame(width: Design.side)
                VStack(spacing: Design.gap2) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: Design.gap2) {
                            pad.frame(minWidth: 416, maxHeight: .infinity, alignment: .top).layoutPriority(1)
                            keys.frame(minWidth: Design.side, maxHeight: .infinity, alignment: .top)
                        }.fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: Design.gap2) { pad; keys }
                    }
                    Activity()
                    if model.plugins.contains(where: { $0.id == "servers" && model.isOn($0) }) {
                        ServersCard { model.go(.page(PageID("servers", "all"))); go(.pages) } settings: { chosenPlugin = "servers"; go(.plugins) }
                    }
                    PluginTiles { if let id = $0 { chosenPlugin = id }; go(.plugins) }
                }.frame(maxWidth: .infinity)
            }.padding(Design.gap3)
        }
        .background(Color(Design.bg)).softkeyLook()
        .navigationTitle(Area.overview.title).navigationSubtitle("")
    }

    private var pad: some View {
        VStack(alignment: .leading, spacing: Design.gap2) {
            CardHeading("Showing now")
            DeviceView(width: 392).frame(maxWidth: .infinity).padding(.vertical, Design.gap1)
        }.frame(maxHeight: .infinity, alignment: .top).card()
    }
    private var keys: some View { KeysCard { model.go(.home); go(.pages) } }
}

// Each of these is a view of its own, so it's only redrawn for its own news

private struct KeysCard: View {
    @Environment(AppModel.self) private var model
    var change: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeading("What the keys open") { LinkButton("Change", action: change) }.padding(.bottom, Design.gap2)
            HStack { Text("Key").frame(width: 104, alignment: .leading); Text("Opens"); Spacer(minLength: 0) }.font(.heading).foregroundStyle(.tone(Design.text1)).padding(.horizontal, Design.gap2).frame(height: 28)
            Hairline()
            row("Centre key", "Home", .home)
            ForEach(Slot.all, id: \.self) { slot in if let page = model.page(on: slot) { row(slot.name, model.name(of: page), .page(page)) } }
            Spacer(minLength: 0)
        }.card()
    }

    private func row(_ key: String, _ name: String, _ route: AppModel.Route) -> some View { KeyRow(key: key, name: name, isShowing: model.route == route) { model.go(route) } }
}

private struct KeyRow: View {
    let key: String, name: String, isShowing: Bool, open: () -> Void
    @Local private var isOver = false
    var body: some View {
        Button(action: open) {
            HStack { Text(key).frame(width: 104, alignment: .leading); Text(name).foregroundStyle(.tone(Design.text1)); Spacer(minLength: 0) }.lineLimit(1)
                .padding(.horizontal, Design.gap2).frame(height: Design.row - 1).background(isShowing ? Color(Design.blueTint2) : isOver ? Color(Design.faint) : .clear).contentShape(.rect)
        }.buttonStyle(.plain).onHover { isOver = $0 }.help("Show \(name) on the dial pad").accessibilityAddTraits(isShowing ? .isSelected : [])
        Hairline()
    }
}

private struct PluginTiles: View {
    @Environment(AppModel.self) private var model
    var open: (Plugin.ID?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Design.gap2) {
            CardHeading("Plugins") { LinkButton("See all") { open(nil) } }
            if model.plugins.isEmpty { Missing("No plugins", "Add one from a folder or a link.") { Button("Add a plugin") { open(nil) }.buttonStyle(Plain()) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Design.gap2, alignment: .top)], alignment: .leading, spacing: Design.gap2) {
                ForEach(model.plugins) { plugin in
                    let health = model.health(of: plugin)
                    TileButton(name: plugin.manifest.name, detail: health.words, symbol: plugin.manifest.symbol ?? "puzzlepiece.extension", ring: health.ring) { open(plugin.id) }
                }
            }
        }.card()
    }
}

/// How a plugin is: a word, and a ring
struct Health { var words: String, ring: Ring, text = Design.text3 }
extension AppModel {
    func health(of plugin: Plugin) -> Health {
        switch plugin.status {
        case .off: Health(words: "Off", ring: .off)
        case .stopped: Health(words: "Stopped", ring: .bad, text: Design.badText)
        case .running where (plugin.inside as? CalendarPlugin)?.access == .refused: Health(words: "No access", ring: .warn, text: Design.warnText)
        case .running where (plugin.inside as? CalendarPlugin)?.access == .notAsked: Health(words: "Waiting for your answer", ring: .warn, text: Design.warnText)
        case .running where plugin.alert != nil: Health(words: plugin.alert!, ring: .warn, text: Design.warnText)
        case .running: Health(words: "Working", ring: .good)
        }
    }
}

private struct FactsCard: View {
    @Environment(AppModel.self) private var model
    var go: (Area) -> Void

    var body: some View {
        let readings = model.readings, now = readings.trail.latest
        VStack(alignment: .leading, spacing: Design.gap2) {
            HStack(spacing: Design.gap3) {
                Face(symbol: "candybarphone", ring: unit.ring)
                VStack(alignment: .leading, spacing: 0) {
                    Text(readings.facts.name).font(.title).foregroundStyle(.tone(Design.text1)).lineLimit(1).help(readings.facts.name)
                    Text(unit.words).foregroundStyle(.tone(Design.text3)).lineLimit(1)
                }
            }
            LabeledContent("Address") { Text(readings.facts.address ?? "No network").textSelection(.enabled) }
            if let started = readings.facts.started { LabeledContent("Up for", value: Say.since(started)) }
            LabeledContent("macOS", value: Self.system)
            LabeledContent("Softkey", value: Updating.version)
            LabeledContent("Volume", value: model.sound.volume.map(Say.percent) ?? "Set on the speaker")
            LabeledContent("Microphone") { Text(!model.sound.hasMic ? "None" : model.sound.isMicMuted ? "Muted" : "On") }
            LabeledContent("Network") {
                HStack(spacing: Design.gap3) {
                    Text("↓ \(now.map { Say.rate($0.down) } ?? "-")").foregroundStyle(.tone(Design.incomingText)).help("Coming in")
                    Text("↑ \(now.map { Say.rate($0.up) } ?? "-")").foregroundStyle(.tone(Design.outgoingText)).help("Going out")
                }.accessibilityElement(children: .ignore).accessibilityLabel(now.map { "\(Say.rate($0.down)) in, \(Say.rate($0.up)) out" } ?? "No reading yet")
            }
            spark
            HStack(spacing: Design.gap1) {
                pad("Load", now.map { Say.percent($0.load) }); pad("Memory", now.map { Say.percent($0.memory) }); pad("Disk", readings.facts.disk.map(Say.percent))
            }.padding(.top, Design.gap1)
            Button("Test the dial pad") { go(.hardware) }.buttonStyle(Outlined()).padding(.top, Design.gap1)
        }.labeledContentStyle(Fact()).lineLimit(1).card()
    }

    private var unit: (words: String, ring: Ring) {
        switch model.unit {
        case .real: ("Dial pad plugged in", .good)
        case .pretend: ("Pretend dial pad", .off)
        case .missing: ("No dial pad plugged in", .off)
        case .refused: ("Dial pad can’t be used", .warn)
        }
    }

    private static let system: String = { let v = ProcessInfo.processInfo.operatingSystemVersion; return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") }()

    private var spark: some View {
        let pieces = model.readings.trail.lines(.live), top = max(pieces.flatMap { $0 }.map { max($0.down, $0.up) }.max() ?? 0, 10_000) * 1.1
        return Sparkline(pieces: pieces, lines: [GraphLine(id: "in", tone: Design.incoming, area: Design.incomingArea, width: 1.25) { $0.down / top }, GraphLine(id: "out", tone: Design.outgoing, width: 1.25) { $0.up / top }])
    }

    private func pad(_ name: String, _ value: String?) -> some View {
        VStack(spacing: 0) { Text(name).font(.label).foregroundStyle(.tone(Design.text3)); Text(value ?? "-").foregroundStyle(.tone(Design.text1)) }
            .padding(.vertical, 6).frame(maxWidth: .infinity).background(Color(Design.faint), in: .rect(cornerRadius: Design.corner)).accessibilityElement(children: .combine)
    }
}

private struct ActionsCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var go: (Area) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Design.gap2) {
            CardHeading("Quick actions")
            if model.sound.hasMic { LinkButton(model.sound.isMicMuted ? "Turn the microphone on" : "Mute the microphone") { model.toggleMic() } }
            LinkButton("Add a plugin") { go(.plugins) }
            LinkButton("Check for updates") { model.showUpdates(with: openWindow) }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

private struct ServersCard: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void
    var settings: () -> Void
    var body: some View {
        let checks = model.readings.checks, now = checks.names.compactMap { checks.checks($0).last?.time }.max() ?? Date()
        VStack(alignment: .leading, spacing: Design.gap2) {
            CardHeading("Servers in the last hour") { LinkButton("Show on the dial pad", action: open) }
            if checks.names.isEmpty {
                Missing("No servers yet", "Say which ones to watch in the plugin’s settings.") { Button("Choose servers", action: settings).buttonStyle(Plain()) }
            } else {
                Grid(alignment: .leading, horizontalSpacing: Design.gap3, verticalSpacing: Design.gap2) {
                    ForEach(checks.names, id: \.self) { name in
                        let last = checks.checks(name).last
                        GridRow {
                            Text(name).lineLimit(1).frame(maxWidth: 140, alignment: .leading).help(name)
                            StateStrip(stretches: checks.bar(name, seconds: 3600, now: now)).frame(maxWidth: .infinity)
                            Text(words(last)).foregroundStyle(.tone(last?.state == .down ? Design.badText : last?.state == .slow ? Design.warnText : Design.text3)).frame(minWidth: 92, alignment: .trailing)
                        }.accessibilityElement(children: .combine)
                    }
                }
                HStack(spacing: Design.gap3) {
                    part("Answered", Design.goodStrip); part("Took over a second", Design.warnStrip); part("No answer", Design.badFill); part("Not checked", Design.line2)
                    Spacer(minLength: 0)
                    Text("Now")
                }.font(.label).foregroundStyle(.tone(Design.text3)).lineLimit(1)
            }
        }.card()
    }
    private func part(_ name: String, _ tone: Design.Tone) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(Color(tone)).frame(width: 12, height: 8); Text(name) }
    }
    private func words(_ check: Check?) -> String {
        guard let check else { return "Checking" }
        return check.state == .down ? "No answer" : check.milliseconds.map(Say.milliseconds) ?? "Answered"
    }
}
