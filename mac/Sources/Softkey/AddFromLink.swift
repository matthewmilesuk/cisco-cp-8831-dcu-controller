import DCUKit
import SwiftUI

/// Fetches a plugin, says what it is, and copies it in only if you agree
struct AddFromLink: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Local private var link = ""
    @FocusState private var typing: Bool
    @Local private var found: FoundPlugin?
    @Local private var problem: String?
    @Local private var looking: Task<Void, Never>?
    var onAdd: (Plugin.ID) -> Void

    init(found: FoundPlugin? = nil, onAdd: @escaping (Plugin.ID) -> Void) {
        _found = Local(initialValue: found)
        self.onAdd = onAdd
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let found { about(found) } else {
                    Section {
                        Text("Link").font(.label).foregroundStyle(.tone(Design.text3)).accessibilityHidden(true)
                        TextField("Link", text: $link, prompt: Text(verbatim: "https://")).labelsHidden().inputBox(focused: typing).focused($typing).onSubmit(look).disabled(looking != nil)
                    } header: { Text("Add a plugin from a link") } footer: {
                        Text("Paste a link to a .zip file, or to a plugin’s folder on GitHub. You’ll see what it is before it’s added.")
                    }
                    if let problem { Section { Note(text: problem, isBad: true) } }
                }
            }.formStyle(CardForm())
            HStack {
                if looking != nil { ProgressView().controlSize(.small); Text("Looking…").foregroundStyle(.tone(Design.text3)) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(Plain())
                if found != nil {
                    Button("Add the plugin", action: add).keyboardShortcut(.defaultAction).buttonStyle(Main())
                } else {
                    Button("Find the plugin", action: look).keyboardShortcut(.defaultAction).buttonStyle(Main()).disabled(link.isEmpty || looking != nil)
                }
            }.padding(Design.gap3)
        }
        .softkeyLook().background(Color(Design.bg))
        .frame(width: 500, height: found == nil ? 250 : 540)
        .onDisappear { looking?.cancel(); found?.discard() }
    }

    @ViewBuilder private func about(_ found: FoundPlugin) -> some View {
        Section {
            HStack(spacing: Design.gap3) {
                Face(symbol: found.manifest.symbol ?? "puzzlepiece.extension")
                VStack(alignment: .leading, spacing: 0) {
                    Text(found.manifest.name).font(.title).foregroundStyle(.tone(Design.text1))
                    Text(found.manifest.summary)
                    Text("Version \(found.manifest.version)" + (found.manifest.author.map { ", says it’s by \($0)" } ?? "")).foregroundStyle(.tone(Design.text3))
                }
            }
            LabeledContent("Came from") { Text(found.source).textSelection(.enabled) }
            if let keys = found.manifest.everywhereKeys { LabeledContent("Keys it wants on every page", value: keys) }
        } footer: { if let problem { Text(problem).foregroundStyle(.tone(Design.badText)) } else { Text("It stays off until you turn it on.") } }
        PluginAccess(manifest: found.manifest)
    }

    private func look() {
        guard looking == nil, !link.isEmpty else { return }
        problem = nil
        looking = Task {
            defer { looking = nil }
            do {
                let new = try await PluginLink.fetch(link)
                if Task.isCancelled { new.discard() } else { found = new }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private func add() {
        guard let found else { return }
        do {
            onAdd(try model.install(from: found.folder, link: found.source))
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
