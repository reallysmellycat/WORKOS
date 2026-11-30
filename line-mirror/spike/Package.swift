// swift-tools-version:5.9
import PackageDescription

// Capture-feasibility spike for macOS. Proves (or disproves) that LINE
// messages can be captured before any product UI is built.
let package = Package(
    name: "CaptureSpike",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "line-capture-spike", targets: ["CaptureSpike"]),
    ],
    dependencies: [
        .package(path: "../core"),
    ],
    targets: [
        .executableTarget(
            name: "CaptureSpike",
            dependencies: [.product(name: "LineMirrorCore", package: "core")]
        ),
    ]
)
