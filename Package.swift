// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Drawbridge",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DrawbridgeCore"),
        .target(name: "DrawbridgeUI", dependencies: ["DrawbridgeCore"]),
        .executableTarget(name: "Drawbridge", dependencies: ["DrawbridgeCore", "DrawbridgeUI"]),
        .executableTarget(name: "PickerPreview", dependencies: ["DrawbridgeCore", "DrawbridgeUI"]),
        .testTarget(name: "DrawbridgeCoreTests", dependencies: ["DrawbridgeCore"]),
    ]
)
