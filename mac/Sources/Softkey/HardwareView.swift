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
        HStack(alignment: .top, spacing: 0) {
            Form {
                Section("Connection") {
                    LabeledContent("Dial pad") { UnitLabel().labelStyle(.titleOnly) }
                    if case .refused(let why) = model.unit { Note(text: why) }
                    if let info = pad.connection?.info {
                        LabeledContent("USB ID", value: info.usbID)
                        LabeledContent("Calls itself", value: info.name)
                        LabeledContent("Made by", value: info.maker)
                        LabeledContent("Speed", value: info.speed)
                    }
                    LabeledContent("Last key", value: pad.lastKey ?? "None yet")
                    Toggle("Use a pretend dial pad", isOn: $model.usesPretend)
                    if model.unit == .missing {
                        Menu("Choose it by hand") {
                            ForEach(others.indices, id: \.self) { i in Button("\(others[i].name) (\(others[i].usbID))") { candidate = others[i] } }
                            if others.isEmpty { Text("No USB devices found") }
                        }.onAppear { others = USB.devices() }
                    }
                }
                Section("Screen") {
                    Choice("Test pattern", selection: $model.testPattern) {
                        Text("None").tag(TestPattern?.none)
                        Divider()
                        ForEach(TestPattern.allCases) { Text($0.rawValue).tag(TestPattern?.some($0)) }
                    }
                    LabeledContent("Contrast") { Slider(value: Binding { Double(pad.look.contrast) } set: { model.setContrast(Int($0.rounded())) }, in: 1...30) { Text("Contrast") }.labelsHidden().frame(width: 130) }
                    Toggle("Backlight", isOn: Binding { pad.look.backlight } set: { model.setBacklight($0) })
                    Button("Show a picture…") { choosing = true }
                }
                Section {
                    Choice("Colour sent", selection: $pad.look.light) {
                        Text("Off").tag(Light.off)
                        Text("ff 00 00").tag(Light.first)
                        Text("00 ff 00").tag(Light.second)
                        Text("00 00 ff").tag(Light.third)
                    }
                } header: { Text("Key lights") } footer: { Text("Which of these is red isn’t settled yet. A real dial pad will show it. The mute key can only be red.") }
            }.formStyle(CardForm()).frame(width: Design.side + Design.gap3 + Design.gap2)
            VSplitView {
                VStack(alignment: .leading, spacing: Design.gap2) {
                    CardHeading("Showing now")
                    GeometryReader { room in DeviceView(width: max(min(392, room.size.width, room.size.height * 392 / 406), 200)).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }.card().padding(.bottom, Design.gap1).frame(minHeight: 300, idealHeight: 440)
                VStack(alignment: .leading, spacing: Design.gap2) {
                    CardHeading("Sent and received") { Text("\(shown.count)").foregroundStyle(.tone(Design.text3)).accessibilityLabel("\(shown.count) messages") }.padding([.horizontal, .top], Design.gap3)
                    if shown.isEmpty { Missing("Nothing yet", "Press a key, or change something on the screen.").padding(.horizontal, Design.gap3); Spacer(minLength: 0) } else { log }
                }.card(padding: 0).padding(.top, Design.gap1).frame(minHeight: 140, idealHeight: 260)
            }.padding([.vertical, .trailing], Design.gap3)
        }
        .softkeyLook().background(Color(Design.bg))
        .navigationTitle(Area.hardware.title).navigationSubtitle("")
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
        .alert("Use \(candidate?.name ?? "") as the dial pad?", isPresented: Binding { candidate != nil } set: { if !$0 { candidate = nil } }) {
            Button("Use It") { if let candidate { model.treatAsDialPad(candidate) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Softkey will send pictures to it. Only do this if you’re sure it is a dial pad, as another device might stop working until it is unplugged.") }
    }

    /// The Mac's own table, for its movable columns, with no stripes
    private var log: some View {
        Table(shown, selection: $picked) {
            TableColumn("Time") { Text($0.time, format: .dateTime.hour().minute().second().secondFraction(.fractional(3))).rowInk(Design.text3) }.width(110)
            TableColumn("Way") { Text($0.isIncoming ? "In" : "Out").rowInk($0.isIncoming ? Design.incomingText : Design.outgoingText) }.width(34)
            TableColumn("What") { Text($0.meaning).rowInk(Design.text2) }.width(min: 120, ideal: 160, max: 220)
            TableColumn("Bytes") { Text($0.hex).font(.code).rowInk(Design.text2) }
        }.tableStyle(.inset(alternatesRowBackgrounds: false)).scrollContentBackground(.hidden).clipShape(.rect(cornerRadius: Design.corner))
    }

    private func copy() {
        let lines = shown.reversed().map { "\($0.time.formatted(.iso8601.time(includingFractionalSeconds: true)))\t\($0.isIncoming ? "in" : "out")\t\($0.meaning)\t\($0.hex)" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
