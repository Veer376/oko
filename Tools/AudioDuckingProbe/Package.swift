// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioDuckingProbe",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AudioDuckingProbe", targets: ["AudioDuckingProbe"])],
    dependencies: [.package(path: "../../Packages/AudioDucking")],
    targets: [
        .executableTarget(name: "AudioDuckingProbe", dependencies: [.product(name: "AudioDucking", package: "AudioDucking")])
    ]
)
