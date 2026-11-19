// swift-tools-version: 6.0
import PackageDescription

// Evaluation only: not part of Oko's Xcode project or shipping code path.
let package = Package(
    name: "STTProbe",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "STTEval"),
        .executableTarget(name: "stt-probe", dependencies: ["STTEval"]),
        .testTarget(name: "STTEvalTests", dependencies: ["STTEval"]),
    ]
)
