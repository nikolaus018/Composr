// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Build and test in release (`-c release`): unoptimised DSP can't keep up with real time.

// Tests need `-enable-testing`, which the compiler can't yet combine with SwiftUI's @State macro, so they build without the app.
let testing = ProcessInfo.processInfo.environment["COMPOSR_TESTING"] != nil

let package = Package(
    name: "Composr",
    platforms: [.macOS("26.0")],
    products: (testing ? [] : [.executable(name: "Composr", targets: ["Composr"])]) + [.executable(name: "composr-cli", targets: ["composr-cli"]), .executable(name: "composr-mcp", targets: ["composr-mcp"])],
    targets: (testing ? [] : [.executableTarget(name: "Composr", dependencies: ["ComposrCore", "ComposrEngine", "ComposrAssist", "ComposrReference"])]) + [
        .target(name: "ComposrCore"),
        .target(name: "ComposrEngine", dependencies: ["ComposrCore"], swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"])]),
        // What an AI assistant can see and do in a song, and the protocol it speaks. No interface.
        .target(name: "ComposrAssist", dependencies: ["ComposrCore", "ComposrEngine"]),
        // Listens to a song someone names: fetches it, splits it into instruments and writes down what they play.
        .target(name: "ComposrReference", dependencies: ["ComposrCore", "ComposrEngine", "ComposrAssist"]),
        .executableTarget(name: "composr-mcp", dependencies: ["ComposrAssist"]),
        .executableTarget(name: "composr-cli", dependencies: ["ComposrCore", "ComposrEngine", "ComposrAssist", "ComposrReference"]),
        .testTarget(name: "ComposrCoreTests", dependencies: ["ComposrCore"]),
        .testTarget(name: "ComposrEngineTests", dependencies: ["ComposrCore", "ComposrEngine"]),
        .testTarget(name: "ComposrAssistTests", dependencies: ["ComposrCore", "ComposrEngine", "ComposrAssist", "ComposrReference"]),
    ],
    swiftLanguageModes: [.v5]
)
