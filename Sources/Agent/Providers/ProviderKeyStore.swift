import Foundation
import Darwin

/// Holds the person's API key for one company in a file only they can read (0600, in a 0700 folder),
/// the same protection Oko gives its ChatGPT tokens. Reads come from disk each time, so a key
/// saved or removed in Settings applies to the next request.
final class ProviderKeyStore: Sendable {
    enum StoreError: Error, Equatable { case invalidKey, storage }

    static var directory: URL { AppDirectories.root.appendingPathComponent("providers", isDirectory: true) }
    private let file: URL

    init(_ provider: KeyedProvider, directory: URL = ProviderKeyStore.directory) {
        file = directory.appendingPathComponent(provider.keyFile)
    }

    var hasKey: Bool { load() != nil }

    func load() -> String? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size < 4096 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.readToEnd() else { return nil }
        let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.isPlausible(key) ? key : nil
    }

    func save(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausible(key) else { throw StoreError.invalidKey }
        let directory = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw StoreError.storage }
        guard chmod(directory.path, 0o700) == 0 else { throw StoreError.storage }
        let temporary = directory.appendingPathComponent(".\(file.lastPathComponent)-\(UUID().uuidString)")
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StoreError.storage }
        let bytes = Array(key.utf8)
        let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd) == 0
        close(fd)
        guard written == bytes.count, synced, rename(temporary.path, file.path) == 0 else {
            unlink(temporary.path)
            throw StoreError.storage
        }
    }

    func remove() throws {
        guard unlink(file.path) == 0 || errno == ENOENT else { throw StoreError.storage }
    }

    /// One line of printable ASCII with no spaces; the API decides whether it is valid.
    static func isPlausible(_ key: String) -> Bool {
        (20...512).contains(key.utf8.count) && key.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 32 && $0.value < 127 }
    }
}
