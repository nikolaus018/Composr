// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Build and test in release (`-c release`): unoptimised DSP can't keep up with real time.

// Tests need `-enable-testing`, which the compiler can't yet combine with SwiftUI's @State macro, so they build without the app.
let testing = ProcessInfo.processInfo.environment["COMPOSR_TESTING"] != nil

let package = Package(
    name: "Composr",
    platforms: [.macOS("15.0")],
    products: (testing ? [] : [.executable(name: "Composr", targets: ["Composr"])]) + [.executable(name: "composr-cli", targets: ["composr-cli"])],
    targets: (testing ? [] : [.executableTarget(name: "Composr", dependencies: ["ComposrCore", "ComposrEngine"])]) + [
        .target(name: "ComposrCore"),
        .target(name: "ComposrEngine", dependencies: ["ComposrCore"], swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"])]),
        .executableTarget(name: "composr-cli", dependencies: ["ComposrCore", "ComposrEngine"]),
        .testTarget(name: "ComposrCoreTests", dependencies: ["ComposrCore"]),
        .testTarget(name: "ComposrEngineTests", dependencies: ["ComposrCore", "ComposrEngine"]),
    ],
    swiftLanguageModes: [.v5]
)
