import Foundation
import Darwin

/// One file transaction contains the host identity, separate registrations, and
/// their rotating token sets. Only ChatGPTAuthorization owns this store.
struct ChatGPTCredentials: Codable, Sendable {
    var hostID = "urn:uuid:" + UUID().uuidString.lowercased()
    var activeID: String?
    var accounts: [Account] = []

    struct Account: Codable, Sendable {
        let clientID: String
        let subject: String
        var email: String?
        var tokens: Tokens?
    }
    struct Tokens: Codable, Sendable {
        let access: String
        let refresh: String
        let id: String
        let scopes: [String]
        let expiresAt: Date
        let earliestRefreshAt: Date?
        var permitsInference: Bool { scopes.contains("chatgpt.tokens.use.direct") }
    }
}

/// A lifetime advisory lock prevents two Oko processes from racing token rotation.
/// Files are never followed through symlinks, and replacements start life as 0600.
final class ChatGPTCredentialStore {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacVoiceCompanion/Harness", isDirectory: true)
    }
    private let directory: URL
    private let lockFD: Int32
    private var file: URL { directory.appendingPathComponent("accounts.json") }

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), chmod(directory.path, 0o700) == 0 else { throw ChatGPTAuthError.storage }
        let fd = open(directory.appendingPathComponent("session.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ChatGPTAuthError.storage }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              fchmod(fd, 0o600) == 0 else { close(fd); throw ChatGPTAuthError.storage }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ChatGPTAuthError.inUse }
        lockFD = fd
    }

    deinit { flock(lockFD, LOCK_UN); close(lockFD) }

    func load() throws -> ChatGPTCredentials? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw ChatGPTAuthError.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o777 == 0o600, info.st_size <= 1_048_576 else { throw ChatGPTAuthError.storage }
        var data = Data(), bytes = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0, data.count + count <= 1_048_576 else { throw ChatGPTAuthError.storage }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(count))
        }
        guard let value = try? JSONDecoder().decode(ChatGPTCredentials.self, from: data),
              value.hostID.hasPrefix("urn:uuid:"),
              UUID(uuidString: String(value.hostID.dropFirst(9))) != nil,
              Set(value.accounts.map(\.clientID)).count == value.accounts.count else { throw ChatGPTAuthError.storage }
        return value
    }

    func save(_ credentials: ChatGPTCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let temporary = directory.appendingPathComponent(".accounts-" + UUID().uuidString)
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ChatGPTAuthError.storage }
        defer { close(fd); unlink(temporary.path) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw ChatGPTAuthError.storage }
                offset += count
            }
        }
        guard fsync(fd) == 0, rename(temporary.path, file.path) == 0 else { throw ChatGPTAuthError.storage }
        let directoryFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directoryFD >= 0 else { throw ChatGPTAuthError.storage }
        defer { close(directoryFD) }
        guard fsync(directoryFD) == 0 else { throw ChatGPTAuthError.storage }
    }
}
