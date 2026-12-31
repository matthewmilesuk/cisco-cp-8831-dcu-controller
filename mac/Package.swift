// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Softkey",
    platforms: [.macOS("26.0")],
    products: [.library(name: "DCUKit", targets: ["DCUKit"])],
    targets: [
        .target(name: "DCUKit", swiftSettings: [.swiftLanguageMode(.v5)],
                linkerSettings: [.linkedFramework("IOUSBHost"), .linkedFramework("IOKit")]),
        .executableTarget(name: "Softkey", dependencies: ["DCUKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "softkey-script", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DCUKitTests", dependencies: ["DCUKit", "softkey-script"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
