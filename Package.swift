// swift-tools-version: 6.0
import PackageDescription

// Build and test in release (`-c release`): unoptimised DSP can't keep up with real time.

let package = Package(
    name: "Composr",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "Composr", targets: ["Composr"]),
        .executable(name: "composr-cli", targets: ["composr-cli"]),
    ],
    targets: [
        .target(name: "ComposrCore"),
        .target(name: "ComposrEngine", dependencies: ["ComposrCore"], swiftSettings: [.unsafeFlags(["-enforce-exclusivity=unchecked"])]),
        .executableTarget(name: "Composr", dependencies: ["ComposrCore", "ComposrEngine"]),
        .executableTarget(name: "composr-cli", dependencies: ["ComposrCore", "ComposrEngine"]),
        .testTarget(name: "ComposrCoreTests", dependencies: ["ComposrCore"]),
        .testTarget(name: "ComposrEngineTests", dependencies: ["ComposrCore", "ComposrEngine"]),
    ],
    swiftLanguageModes: [.v5]
)
