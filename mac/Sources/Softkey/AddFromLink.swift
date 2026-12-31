import DCUKit
import SwiftUI

/// Fetches a plugin, says what it is, and copies it in only if you agree
struct AddFromLink: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Local private var link = ""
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
                        TextField("Link", text: $link, prompt: Text(verbatim: "https://")).onSubmit(look).disabled(looking != nil)
                    } header: { Text("Add a Plugin from a Link") } footer: {
                        Text("Paste a link to a .zip file, or to a plugin’s folder on GitHub. You’ll see what it is before it’s added.")
                    }
                    if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) } }
                }
            }.formStyle(.grouped)
            HStack {
                if looking != nil { ProgressView().controlSize(.small); Text("Looking…").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if found != nil {
                    Button("Add Plugin", action: add).keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue", action: look).keyboardShortcut(.defaultAction).disabled(link.isEmpty || looking != nil)
                }
            }.padding(20)
        }
        .frame(width: 500, height: found == nil ? 270 : 560)
        .onDisappear { looking?.cancel(); found?.discard() }
    }

    @ViewBuilder private func about(_ found: FoundPlugin) -> some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: found.manifest.symbol ?? "puzzlepiece.extension").font(.system(size: 30)).foregroundStyle(.tint).frame(width: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(found.manifest.name).font(.title2.bold())
                    Text(found.manifest.summary)
                    Text("Version \(found.manifest.version)" + (found.manifest.author.map { ", says it’s by \($0)" } ?? "")).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 6)
            LabeledContent("Came From") { Text(found.source).textSelection(.enabled) }
            if let keys = found.manifest.everywhereKeys { LabeledContent("Keys It Wants on Every Page", value: keys) }
        } footer: { if let problem { Text(problem).foregroundStyle(.orange) } else { Text("It stays off until you turn it on.") } }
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
