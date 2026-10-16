import Foundation
import Darwin

// This executable is a transport client only. TCC-sensitive calls run in Companion.
var requestMayHaveBeenSent = false
do {
    var args = Array(CommandLine.arguments.dropFirst())
    if args == ["--help"] || args.isEmpty {
        print("""
        companion-control --session /absolute/session.json --id UUID COMMAND [--args /absolute/arguments.json]
        Commands: doctor, apps, windows, snapshot, menus, screenshot, act, click, edit, key, type, paste, scroll, menu, status
        --args - reads a JSON object from stdin. A lost connection is not safe to replay with a new ID.
        status arguments: {"operationID":"original-UUID"}
        """)
        exit(0)
    }
    func option(_ name: String) throws -> String? {
        guard let index = args.firstIndex(of: name) else { return nil }
        guard index + 1 < args.count else { throw ControlFailure("usage", "Missing value for \(name).") }
        let value = args[index + 1]; args.removeSubrange(index...index + 1); return value
    }
    guard let file = try option("--session"), file.hasPrefix("/"),
          let operation = try option("--id"), let operationID = UUID(uuidString: operation) else {
        throw ControlFailure("usage", "Provide an absolute --session path and explicit --id UUID. Generate a new UUID only for a new operation.")
    }
    let input = try option("--args")
    guard args.count == 1, !args[0].hasPrefix("-") else { throw ControlFailure("usage", "Provide one command.") }
    var info = stat()
    guard lstat(file, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else {
        throw ControlFailure("session_file", "Session file must be an owner-only regular file owned by the current user.")
    }
    let session = try JSONDecoder().decode(ControlSession.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    let arguments: ControlValue
    if let input {
        let data = input == "-" ? FileHandle.standardInput.readDataToEndOfFile() : try Data(contentsOf: URL(fileURLWithPath: input))
        guard data.count <= ControlSocketIO.requestLimit else { throw ControlFailure("frame_limit", "Arguments exceed 1 MiB.") }
        arguments = try JSONDecoder().decode(ControlValue.self, from: data)
        guard case .object = arguments else { throw ControlFailure("arguments", "Arguments must be a JSON object.") }
    } else { arguments = .object([:]) }
    guard lstat(session.socketPath, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK, info.st_mode & 0o077 == 0 else {
        throw ControlFailure("socket_identity", "Socket is absent or not owned/protected by the current user.")
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ControlFailure("socket_failed", "Could not create client socket.") }
    defer { Darwin.close(fd) }
    ControlSocketIO.configure(fd)
    guard try ControlSocketIO.withAddress(session.socketPath, { Darwin.connect(fd, $0, $1) }) == 0 else {
        throw ControlFailure("app_unavailable", "Companion is not serving this session. Do not substitute another session for an old operation.")
    }
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw ControlFailure("socket_identity", "Server peer user mismatch.") }
    let request = ControlRequest(session: session, operationID: operationID, command: args[0], arguments: arguments)
    requestMayHaveBeenSent = true
    try ControlSocketIO.write(JSONEncoder().encode(request), to: fd)
    let result = try ControlSocketIO.read(fd, limit: ControlSocketIO.replyLimit)
    let reply = try JSONDecoder().decode(ControlReply.self, from: result)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(reply)); FileHandle.standardOutput.write(Data([10]))
    exit(reply.outcome == .refused ? 2 : reply.outcome == .indeterminate ? 3 : 0)
} catch {
    let error = error as? ControlFailure ?? ControlFailure("invalid_input", "Invalid arguments, session file or server response.")
    let failure = ControlReply(outcome: requestMayHaveBeenSent ? .indeterminate : .refused,
        code: error.code, message: error.message + (requestMayHaveBeenSent ? " Request may have been admitted; query its original operation ID before another mutation." : ""))
    if let data = try? JSONEncoder().encode(failure) { FileHandle.standardError.write(data); FileHandle.standardError.write(Data([10])) }
    exit(1)
}
