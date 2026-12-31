import DCUKit
import SwiftUI

/// Everything at a glance, with the dial pad in the middle of it
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    var go: (Area) -> Void
    @SceneStorage("plugin") private var chosenPlugin = ""

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 10) {
                    StatusPanel(go: go)
                    SoundPanel()
                }.frame(width: 280)
                VStack(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            pad.frame(minWidth: 420, maxHeight: .infinity).layoutPriority(1)
                            keys.frame(minWidth: 310, maxHeight: .infinity, alignment: .top)
                        }.fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: 10) { pad; keys }
                    }
                    Activity()
                    if model.plugins.contains(where: { $0.id == "servers" && model.isOn($0) }) { ServersPanel { open(PageID("servers", "all")) } }
                    PluginTiles { if let id = $0 { chosenPlugin = id }; go(.plugins) }
                }.frame(maxWidth: .infinity)
            }.padding(12)
        }
        .background(Look.page).softkeyLook()
        .navigationTitle("Overview").navigationSubtitle("")
    }

    private var pad: some View {
        DeviceView(width: 372).padding(.top, 14).padding(.bottom, 24).frame(maxWidth: .infinity).panel()
    }
    private var keys: some View { KeysPanel { model.go(.home); go(.pages) } }

    private func open(_ page: PageID) {
        model.go(.page(page))
        go(.pages)
    }
}

// Each of these is a view of its own, so it's only redrawn for its own news

private struct KeysPanel: View {
    @Environment(AppModel.self) private var model
    var change: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("On the Keys") { LinkButton("Change", action: change) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 6) {
                let route = model.route
                KeyTile(name: "Home", detail: "Centre Key", bitmap: model.bitmap(for: .home), isShowing: route == .home) { model.go(.home) }.equatable()
                ForEach(Slot.all, id: \.self) { slot in
                    if let page = model.page(on: slot) {
                        KeyTile(name: model.name(of: page), detail: slot.name, bitmap: model.bitmap(for: .page(page)), isShowing: route == .page(page)) { model.go(.page(page)) }.equatable()
                    }
                }
            }
            Spacer(minLength: 0)
        }.panel()
    }
}

private struct PluginTiles: View {
    @Environment(AppModel.self) private var model
    var open: (Plugin.ID?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeading("Plugins") { LinkButton("See all") { open(nil) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 4)], spacing: 6) {
                ForEach(model.plugins) { plugin in
                    let health = model.health(of: plugin)
                    TileButton(name: plugin.manifest.name, detail: health.words, symbol: plugin.manifest.symbol ?? "puzzlepiece.extension", ring: health.ring, detailColour: health.text) { open(plugin.id) }
                }
            }
        }.panel()
    }
}

/// What a key opens, as it looks now. The ring is on the one that's showing.
private struct KeyTile: View, @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.detail == b.detail && a.isShowing == b.isShowing && a.bitmap == b.bitmap }
    let name: String, detail: String, bitmap: Bitmap, isShowing: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Screen(bitmap: bitmap, width: 76).clipShape(.rect(cornerRadius: 3)).padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isShowing ? Look.accent : Look.ring, lineWidth: isShowing ? 2 : 1)).padding(.bottom, 3)
                Text(name).lineLimit(1)
                Text(detail).font(.small).foregroundStyle(isShowing ? Look.accent : Look.quiet).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(.vertical, 6).contentShape(.rect)
        }.buttonStyle(TilePress()).accessibilityElement(children: .combine).accessibilityAddTraits(isShowing ? .isSelected : [])
    }
}

/// How a plugin is, in a word and a colour
struct Health { var words: String, ring: Color, text: Color }
extension AppModel {
    func health(of plugin: Plugin) -> Health {
        switch plugin.status {
        case .off: Health(words: "Off", ring: Look.ring, text: Look.quiet)
        case .stopped: Health(words: "Stopped", ring: Look.bad, text: Look.badText)
        case .running where (plugin.inside as? CalendarPlugin)?.access == .refused: Health(words: "No access", ring: Look.amber, text: Look.amberText)
        case .running where plugin.alert != nil: Health(words: plugin.alert!, ring: Look.amber, text: Look.amberText)
        case .running: Health(words: "On", ring: Look.accent, text: Look.accent)
        }
    }
}

private struct StatusPanel: View {
    @Environment(AppModel.self) private var model
    var go: (Area) -> Void

    var body: some View {
        let readings = model.readings, now = readings.trail.latest, on = model.plugins.filter(model.isOn), stopped = on.filter { if case .stopped = $0.status { true } else { false } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PadDrawing().frame(width: 30, height: 30)
                Text(readings.facts.name).font(.heading).lineLimit(1)
            }.padding(.bottom, 8)
            row("Dial pad") { UnitLabel().labelStyle(.titleOnly) }
            row("Address") { Text(readings.facts.address ?? "No network").textSelection(.enabled) }
            if let started = readings.facts.started { row("Up for") { Text(Say.since(started)) } }
            row("macOS") { Text(Self.system) }
            row("Softkey") { Text(Updating.version) }
            Hairline().padding(.vertical, 8)
            row("Plugins running", Look.accent) { Text("\(on.count - stopped.count) of \(on.count)").fontWeight(.medium).foregroundStyle(stopped.isEmpty ? Look.goodText : Look.badText) }
            row("Network") {
                HStack(spacing: 8) {
                    Text("↓ \(Say.rate(now?.down ?? 0))").foregroundStyle(Look.cyanText)
                    Text("↑ \(Say.rate(now?.up ?? 0))").foregroundStyle(Look.purple)
                }.fontWeight(.medium).accessibilityElement(children: .ignore).accessibilityLabel("Receiving \(Say.rate(now?.down ?? 0)), sending \(Say.rate(now?.up ?? 0))")
            }
            spark.frame(height: 40).padding(.top, 6)
            HStack(spacing: 6) {
                chip("Load", now.map { Say.percent($0.load) }); chip("Memory", now.map { Say.percent($0.memory) }); chip("Disk", readings.facts.disk.map(Say.percent))
            }.padding(.vertical, 10)
            VStack(spacing: 8) {
                Button("Test the Dial Pad") { go(.hardware) }
                Button("Add a Plugin") { go(.plugins) }
            }.buttonStyle(Outlined(wide: true))
        }.panel()
    }

    private static let system: String = { let v = ProcessInfo.processInfo.operatingSystemVersion; return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") }()

    private var spark: some View {
        let pieces = model.readings.trail.lines(.live), top = max(pieces.flatMap { $0 }.map { max($0.down, $0.up) }.max() ?? 0, 10_000) * 1.1
        return Sparkline(pieces: pieces, lines: [GraphLine(id: "down", colour: Look.cyan, isFilled: true) { $0.down / top }, GraphLine(id: "up", colour: Look.purple) { $0.up / top }])
    }

    private func row(_ name: String, _ colour: Color = Look.text, @ViewBuilder value: () -> some View) -> some View {
        LabeledContent { value().lineLimit(1) } label: { Text(name).foregroundStyle(colour) }.labeledContentStyle(Row()).frame(height: 26)
    }

    private func chip(_ name: String, _ value: String?) -> some View {
        HStack(spacing: 4) { Text(name).foregroundStyle(Look.quiet); Text(value ?? "–").fontWeight(.medium).monospacedDigit() }
            .font(.small).lineLimit(1).frame(maxWidth: .infinity).frame(height: 30).background(Look.bar, in: .rect(cornerRadius: 4)).accessibilityElement(children: .combine)
    }
}

/// The dial pad in a few lines
private struct PadDrawing: View {
    var body: some View {
        Canvas { context, size in
            let u = size.width / 30
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path { Path(roundedRect: CGRect(x: x * u, y: y * u, width: w * u, height: h * u), cornerRadius: r * u) }
            context.fill(box(1, 1, 28, 28, 4), with: .color(Look.bar))
            context.stroke(box(1, 1, 28, 28, 4), with: .color(Look.quiet), lineWidth: 1)
            context.fill(box(5, 5, 20, 8, 1), with: .color(Look.accent.opacity(0.75)))
            for row in 0..<3 { for column in 0..<4 { context.fill(box(5.5 + CGFloat(column) * 5.3, 16 + CGFloat(row) * 3.8, 3.4, 2, 0.6), with: .color(Look.quiet)) } }
        }.accessibilityHidden(true)
    }
}

/// The Mac's own volume and microphone, which the keys change
private struct SoundPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            LabeledContent("Volume", value: model.sound.volume.map(Say.percent) ?? "Fixed").frame(height: 26)
            Hairline().padding(.vertical, 6)
            HStack {
                Text("Microphone")
                Spacer()
                Text(!model.sound.hasMic ? "None" : model.sound.isMicMuted ? "Off" : "On").foregroundStyle(model.sound.isMicMuted ? Look.badText : Look.quiet)
                if model.sound.hasMic { Button(model.sound.isMicMuted ? "Turn On" : "Mute") { model.toggleMic() }.buttonStyle(Outlined()) }
            }.frame(height: 28)
        }.labeledContentStyle(Row()).panel()
    }
}

private struct ServersPanel: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void
    var body: some View {
        let checks = model.readings.checks, now = checks.names.compactMap { checks.checks($0).last?.time }.max() ?? Date()
        VStack(alignment: .leading, spacing: 10) {
            PanelHeading("Servers") { LinkButton("See on the dial pad", action: open) }
            if checks.names.isEmpty {
                Text("Nothing to show yet. Add your servers in the plugin’s settings.").foregroundStyle(Look.quiet)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 11) {
                    ForEach(checks.names, id: \.self) { name in
                        let last = checks.checks(name).last
                        GridRow {
                            Text(name).lineLimit(1).frame(maxWidth: 130, alignment: .leading)
                            QualityBar(stretches: checks.bar(name, seconds: 3600, now: now)).frame(maxWidth: .infinity)
                            Text(words(last)).foregroundStyle(last?.state == .down ? Look.badText : last?.state == .slow ? Look.amberText : Look.quiet).monospacedDigit().frame(minWidth: 76, alignment: .trailing)
                        }.accessibilityElement(children: .combine)
                    }
                }
                HStack { Text("An hour ago"); Spacer(); Text("Green answered, amber was slow, red didn’t"); Spacer(); Text("Now") }.font(.system(size: 11)).foregroundStyle(Look.quiet)
            }
        }.panel()
    }
    private func words(_ check: Check?) -> String {
        guard let check else { return "Checking" }
        return check.state == .down ? "Down" : check.milliseconds.map(Say.milliseconds) ?? "Up"
    }
}
