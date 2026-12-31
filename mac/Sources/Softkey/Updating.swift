import AppKit
import DCUKit
import Observation
import SwiftUI

/// Checking for a new version and installing it. The careful parts are Updates and Swap, in DCUKit.
@MainActor @Observable
final class Updating {
    enum State: Equatable {
        case idle, looking, ready(Update), fetching(Update), byHand(Update)
        case said(String, isProblem: Bool)
    }
    private(set) var state = State.idle
    /// Said once, after an update
    private(set) var news: String?
    /// An update went wrong while no window was open to say so
    var wantsWindow = false
    @ObservationIgnored private var work: Task<Void, Never>?

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
    private static var system: String { let v = ProcessInfo.processInfo.operatingSystemVersion; return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" }
    private static let downloads = URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Softkey").appending(path: "Updates")

    /// Quietly: only say something if there is a new version
    func look(quietly: Bool = false) {
        if work != nil { return }
        if quietly, case .ready = state { return }
        news = nil
        if !quietly { state = .looking }
        work = Task {
            defer { work = nil }
            do {
                switch try await Updates.standard.look(installed: Self.version, system: Self.system) {
                case .newer(let update): state = .ready(update)
                case let other:
                    if quietly { return }
                    state = switch other {
                    case .notSetUp: .said("Updates aren’t set up yet.", isProblem: false)
                    case .nothingYet: .said("No updates yet.", isProblem: false)
                    default: .said("You have the latest version.", isProblem: false)
                    }
                }
            } catch { if !quietly { state = .said(error.localizedDescription, isProblem: true) } }
        }
    }

    func install(_ update: Update) {
        guard work == nil else { return }
        state = .fetching(update)
        work = Task {
            defer { work = nil }
            do {
                let image = try await Updates.standard.download(update, to: Self.downloads), app = Bundle.main.bundleURL
                guard Swap.isPossible(for: app) else {
                    NSWorkspace.shared.open(image)
                    return state = .byHand(update)
                }
                try await Task.detached {
                    let swap = try Swap.prepare(image: image, version: update.version, for: app)
                    do { try swap.perform() } catch { swap.discard(); throw error }
                    // From here the new one is in place, so carry on even if tidying up fails
                    try? FileManager.default.removeItem(at: image)
                    try swap.relaunch()
                }.value
                NSApp.terminate(nil)
            } catch { state = .said(error.localizedDescription, isProblem: true) }
        }
    }

    /// Called when the app has opened. If that was part of an update, finish it.
    func finish() {
        switch Swap.ending(of: CommandLine.arguments, app: Bundle.main.bundleURL) {
        case .updated(let swap):
            swap.arrived()
            Task {
                // If it was going to fall over, it would have by now
                try? await Task.sleep(for: .seconds(3))
                if swap.settle() { news = "Softkey is now version \(Self.version)." }
            }
        case .failed(let swap):
            swap.discard()
            state = .said("The new version didn’t start, so the old one was put back.", isProblem: true)
            wantsWindow = true
        case nil: break
        }
        #if DEBUG
        if CommandLine.arguments.contains("--try-update") {
            Task {
                look()
                await work?.value
                print("looked:", state)
                if case .ready(let update) = state { install(update); await work?.value; print("installed:", state) }
            }
        }
        #endif
    }

    #if DEBUG
    /// For pictures
    func pretend(_ state: State) { self.state = state }
    #endif
}

extension AppModel {
    func showUpdates(with openWindow: OpenWindowAction) {
        openWindow(id: UpdateView.window)
        NSApp.activate()
        if case .ready = updating.state { return }
        checkForUpdates()
    }
}

struct UpdateButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var title = "Check for Updates…"
    var body: some View {
        Button(title) { model.showUpdates(with: openWindow) }
    }
}

struct UpdateView: View {
    static let window = "updates"
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private var updating: Updating { model.updating }

    var body: some View {
        HStack(alignment: .top, spacing: Design.gap4) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(headline).font(.title).foregroundStyle(.tone(Design.text1))
                if let detail { Text(detail).textSelection(.enabled) }
                if isBusy { ProgressView().progressViewStyle(.linear).padding(.top, 4) }
                Spacer(minLength: 8)
                HStack {
                    Spacer()
                    if case .ready(let update) = updating.state {
                        Button("Not now", role: .cancel) { dismiss() }.buttonStyle(Plain()).keyboardShortcut(.cancelAction)
                        Button("Install and reopen") { updating.install(update) }.buttonStyle(Main()).keyboardShortcut(.defaultAction)
                    } else if !isBusy {
                        Button("Close") { dismiss() }.buttonStyle(Plain()).keyboardShortcut(.defaultAction)
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .padding(20).frame(width: 440).softkeyLook().background(Color(Design.bg))
    }

    private var isBusy: Bool { switch updating.state { case .looking, .fetching: true; default: false } }
    private var headline: String {
        switch updating.state {
        case .idle: updating.news ?? "Softkey \(Updating.version)"
        case .looking: "Checking for updates…"
        case .ready(let update): "Softkey \(update.version) is ready."
        case .fetching(let update): "Installing Softkey \(update.version)…"
        case .byHand(let update): "Softkey \(update.version) is open in the Finder."
        case .said(let text, _): text
        }
    }
    private var detail: String? {
        switch updating.state {
        case .ready(let update): (update.notes.isEmpty ? "" : update.notes + "\n\n") + "You have \(Updating.version). Your settings and plugins are kept."
        case .fetching: "It will close and open again by itself."
        case .byHand: "This copy can’t replace itself. Quit Softkey, then drag the new one to where you keep it."
        case .said(_, let isProblem): isProblem ? "You still have version \(Updating.version)." : "This is version \(Updating.version)."
        case .idle, .looking: nil
        }
    }
}
