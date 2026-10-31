// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CompanionParakeetWorker",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "16d0a17471f3da6083b44aaea4c07d1989239140")
    ],
    targets: [
        .executableTarget(name: "CompanionParakeetWorker", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .executableTarget(name: "CompanionPhononWorker", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio")
        ])
    ]
)
