// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "MVCIsland", platforms: [.macOS(.v14)], products: [
    .library(name: "MVCIslandCore", targets: ["MVCIslandCore"]),
    .library(name: "MVCIslandUI", targets: ["MVCIslandUI"])
], dependencies: [.package(path: "../DynamicNotchKit")], targets: [
    .target(name: "MVCIslandCore"),
    .target(name: "MVCIslandUI", dependencies: ["MVCIslandCore", .product(name: "DynamicNotchKit", package: "DynamicNotchKit")], resources: [.process("Resources")]),
    .testTarget(name: "MVCIslandCoreTests", dependencies: ["MVCIslandCore"]),
    .testTarget(name: "MVCIslandUITests", dependencies: ["MVCIslandCore", "MVCIslandUI"])
])
