import SwiftUI

/// @State is a macro in the macOS 27 SDK, and only full Xcode includes its plug-in.
/// This is the same thing without the macro, so the Command Line Tools can build the app too.
typealias Local<Value> = SwiftUI.State<Value>
