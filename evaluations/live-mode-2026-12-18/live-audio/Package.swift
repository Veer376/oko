// swift-tools-version: 6.0
// Live-mode audio tests: Apple's on-device live transcriber, FluidAudio's streaming
// Parakeet end-of-utterance model and Silero VAD. FluidAudio is pinned to the
// revision Oko's speech workers use (Workers/Speech/Package.swift).
import PackageDescription

let package = Package(
    name: "LiveAudioTests",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "16d0a17471f3da6083b44aaea4c07d1989239140")
    ],
    targets: [
        .target(name: "TestAudio"),
        .executableTarget(name: "AppleSTT", dependencies: ["TestAudio"]),
        .executableTarget(name: "ParakeetEOU", dependencies: ["TestAudio", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "UltraPoints", dependencies: ["TestAudio", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "LiveTurn", dependencies: ["TestAudio", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "SileroVAD", dependencies: ["TestAudio", .product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
