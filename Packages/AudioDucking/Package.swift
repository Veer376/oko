// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "AudioDucking", platforms: [.macOS(.v14)],
    products: [.library(name: "AudioDucking", targets: ["AudioDucking"])],
    targets: [
        .target(name: "DuckingDSP", linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "AudioDucking", dependencies: ["DuckingDSP"]),
        .testTarget(name: "AudioDuckingTests", dependencies: ["AudioDucking", "DuckingDSP"])
    ])
