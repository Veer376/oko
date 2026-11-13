// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OkoVoiceWorkers",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "16d0a17471f3da6083b44aaea4c07d1989239140")
    ],
    targets: [
        .executableTarget(name: "ParakeetWorker", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .executableTarget(name: "PhononWorker", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio")
        ])
    ]
)
