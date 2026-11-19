import Foundation

/// The stable root for app-owned files, independent of the bundle's display name.
enum AppDirectories {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Oko", isDirectory: true)
    }
}
