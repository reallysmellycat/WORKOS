// swift-tools-version:5.9
import PackageDescription

// Platform-neutral core of LINE Mirror. Foundation only, so it builds and
// tests on Linux (CI) as well as iOS/macOS.
let package = Package(
    name: "LineMirrorCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LineMirrorCore", targets: ["LineMirrorCore"]),
    ],
    targets: [
        .target(name: "LineMirrorCore"),
        .testTarget(name: "LineMirrorCoreTests", dependencies: ["LineMirrorCore"]),
    ]
)
