#if DEBUG
import DCUKit
import SwiftUI

/// Takes pictures of the app's own windows, for checking the design:
///     Softkey --snapshots FOLDER [--dark YES]
@MainActor enum Snapshot {
    static let show = Notification.Name("SnapshotShow")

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
            window.makeKeyAndOrderFront(nil)
            for area in Area.allCases {
                NotificationCenter.default.post(name: show, object: area)
                if area == .pages { model.go(.page(PageID("this-computer", "load"))) }
                if area == .hardware { model.go(.home); for key in [Key.soft1, .soft2, .ok, .soft1] { model.pad.press(key); try? await Task.sleep(for: .milliseconds(150)) } }
                try? await Task.sleep(for: .seconds(2.5))
                capture(window, to: folder.appending(path: "\(area)\(dark ? "-dark" : "").png"))
            }
            exit(0)
        }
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
