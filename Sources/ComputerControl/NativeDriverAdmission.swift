import Foundation

/// Orders pipe writes with both Stop and grant revocation. Any written bytes
/// make delivery uncertain: EOF can terminate a valid JSON line without '\n'.
final class NativeDriverAdmission: @unchecked Sendable {
    private let lock = NSLock()
    private var grant: ResourcePermissionLease?
    private var retired = false
    private var sent = false
    private var mutation = false
    private var mutationSent = false
    var wasSent: Bool { lock.withLock { sent } }
    var wasMutationSent: Bool { lock.withLock { mutationSent } }
    func beginMutation() { lock.withLock { mutation = true } }
    // Inventory is permitted without an app grant, but still fenced by Stop.
    func authorizeDiscovery() { authorize(ResourcePermissionLease()) }
    var isAuthorized: Bool { lock.withLock { !retired && grant?.isValid == true } }
    func authorize(_ grant: ResourcePermissionLease) { lock.withLock { self.grant = grant } }
    func fence() { lock.withLock { retired = true } }
    func write(_ write: () -> Int) throws -> Int {
        try lock.withLock {
            guard !retired, let grant, let count = grant.whileValid(write) else {
                throw NativeDriverFailure(reason: .cancelled, delivery: .notDispatched)
            }
            if count > 0 { sent = true; if mutation { mutationSent = true } }
            return count
        }
    }
}
