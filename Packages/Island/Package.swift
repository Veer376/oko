// swift-tools-version: 6.0
import PackageDescription

let package = Package(name: "Island", platforms: [.macOS(.v14)], products: [
    .library(name: "IslandCore", targets: ["IslandCore"]),
    .library(name: "IslandUI", targets: ["IslandUI"])
], dependencies: [.package(path: "../DynamicNotchKit")], targets: [
    .target(name: "IslandCore"),
    .target(name: "IslandUI", dependencies: ["IslandCore", .product(name: "DynamicNotchKit", package: "DynamicNotchKit")], resources: [.process("Resources")]),
    .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore"]),
    .testTarget(name: "IslandUITests", dependencies: ["IslandCore", "IslandUI"])
])
