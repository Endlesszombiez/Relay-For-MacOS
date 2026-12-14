// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Relay",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Relay", dependencies: ["RelayCore"], path: "macos/Relay"),
        .target(name: "RelayCore", path: "macos/RelayCore"),
        .testTarget(name: "RelayTests", dependencies: ["RelayCore"], path: "macos/RelayTests")
    ])
