import Foundation

/// Stable test assets are anchored here rather than relative to each test file's depth.
enum TestPaths {
    static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let repository = tests.deletingLastPathComponent()

    static func fixture(_ name: String) -> URL {
        tests.appendingPathComponent("Fixtures", isDirectory: true).appendingPathComponent(name)
    }
}
