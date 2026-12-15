// swift-tools-version: 5.9
import PackageDescription

// NotchDeck — Phase 1+ (see README.md). Open this Package.swift in Xcode
// (File > Open) to work on it as a project; or `swift build` / `swift run`.
let package = Package(
    name: "NotchDeck",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NotchDeck", targets: ["NotchDeck"]),
        .library(name: "NotchDeckCore", targets: ["NotchDeckCore"]),
    ],
    targets: [
        .target(name: "NotchDeckCore"),
        .executableTarget(
            name: "NotchDeck",
            dependencies: ["NotchDeckCore"]
        ),
        .testTarget(
            name: "NotchDeckTests",
            dependencies: ["NotchDeckCore"]
        ),
    ]
)
