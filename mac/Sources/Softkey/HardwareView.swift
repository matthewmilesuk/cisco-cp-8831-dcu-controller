import DCUKit
import SwiftUI
import UniformTypeIdentifiers

struct HardwareView: View {
    @Environment(AppModel.self) private var model
    @Local private var hidesRows = true
    @Local private var choosing = false
    @Local private var others: [DeviceInfo] = []
    @Local private var candidate: DeviceInfo?
    @Local private var picked: Traffic.ID?

    private var shown: [Traffic] { model.pad.traffic.filter { !(hidesRows && $0.isScreenRow) }.reversed() }

    var body: some View {
        @Bindable var model = model
        @Bindable var pad = model.pad
        VSplitView {
            HStack(spacing: 0) {
                Stage()
                Form {
                    Section("Connection") {
                        LabeledContent("Dial Pad") { UnitLabel().labelStyle(.titleOnly) }
                        if case .refused(let why) = model.unit { Text(why).font(.small).foregroundStyle(Look.quiet) }
                        if let info = pad.connection?.info {
                            LabeledContent("USB ID", value: info.usbID)
                            LabeledContent("Calls Itself", value: info.name)
                            LabeledContent("Made By", value: info.maker)
                            LabeledContent("Speed", value: info.speed)
                        }
                        LabeledContent("Last Key", value: pad.lastKey ?? "None yet")
                        Toggle("Pretend Dial Pad", isOn: $model.usesPretend)
                        if model.unit == .missing {
                            Menu("Not Finding It?") {
                                ForEach(others.indices, id: \.self) { i in Button("\(others[i].name) (\(others[i].usbID))") { candidate = others[i] } }
                                if others.isEmpty { Text("No USB devices found") }
                            }.onAppear { others = USB.devices() }
                        }
                    }
                    Section("Screen") {
                        Choice("Test Pattern", selection: $model.testPattern) {
                            Text("None").tag(TestPattern?.none)
                            Divider()
                            ForEach(TestPattern.allCases) { Text($0.rawValue).tag(TestPattern?.some($0)) }
                        }
                        Button("Show a Picture…") { choosing = true }
                        LabeledContent("Contrast") { Slider(value: Binding { Double(pad.look.contrast) } set: { model.setContrast(Int($0.rounded())) }, in: 1...30) { Text("Contrast") }.labelsHidden().frame(width: 150) }
                        Toggle("Backlight", isOn: Binding { pad.look.backlight } set: { model.setBacklight($0) })
                    }
                    Section {
                        Choice("Colour Sent", selection: $pad.look.light) {
                            Text("Off").tag(Light.off)
                            Text("ff 00 00").tag(Light.first)
                            Text("00 ff 00").tag(Light.second)
                            Text("00 00 ff").tag(Light.third)
                        }
                    } header: { Text("Key Lights") } footer: { Text("Which of these is red isn’t settled yet. A real unit will show it. The mute key can only be red.") }
                }.formStyle(PanelForm()).frame(width: 330)
            }.frame(minHeight: 400, idealHeight: 580)
            Table(shown, selection: $picked) {
                TableColumn("Time") { Text($0.time, format: .dateTime.hour().minute().second().secondFraction(.fractional(3))).monospacedDigit().foregroundStyle(Look.quiet) }.width(110)
                TableColumn("") { Image(systemName: $0.isIncoming ? "arrow.down" : "arrow.up").foregroundStyle($0.isIncoming ? Look.goodText : Look.quiet).accessibilityLabel($0.isIncoming ? "Received" : "Sent") }.width(18)
                TableColumn("What") { Text($0.meaning) }.width(min: 120, ideal: 160, max: 220)
                TableColumn("Bytes") { Text($0.hex).font(.system(size: 12, design: .monospaced)) }
            }.scrollContentBackground(.hidden).background(Look.page).frame(minHeight: 120, idealHeight: 190)
        }
        .softkeyLook().background(Look.page)
        .navigationTitle("Hardware").navigationSubtitle("\(shown.count) packets")
        .toolbar {
            ToolbarItem { Toggle("Hide Screen Rows", systemImage: "line.3.horizontal.decrease", isOn: $hidesRows).help("Leave out the packets that draw the screen") }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button(pad.recordsTraffic ? "Pause" : "Record", systemImage: pad.recordsTraffic ? "pause" : "record.circle") { pad.recordsTraffic.toggle() }.help("Pause or carry on recording")
                Button("Clear", systemImage: "trash") { pad.clearTraffic() }.help("Empty the list")
                Button("Copy", systemImage: "doc.on.doc", action: copy).help("Copy the list")
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let picture = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { model.picture = Bitmap(image: picture) }
        }
        .alert("Use “\(candidate?.name ?? "")” as the dial pad?", isPresented: Binding { candidate != nil } set: { if !$0 { candidate = nil } }) {
            Button("Use It") { if let candidate { model.treatAsDialPad(candidate) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The app will send screen data to it. Only do this if you’re sure it is a dial pad, as other devices may not like it.") }
    }

    private func copy() {
        let lines = shown.reversed().map { "\($0.time.formatted(.iso8601.time(includingFractionalSeconds: true)))\t\($0.isIncoming ? "in" : "out")\t\($0.meaning)\t\($0.hex)" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
