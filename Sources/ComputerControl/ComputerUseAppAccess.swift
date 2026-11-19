import Foundation

/// One turn's consent decisions. The store owns the grants; a script can
/// neither select a permission identity nor reopen declined/revoked access.
@MainActor
final class ComputerUseAppAccess {
    private let store: ResourcePermissionStore
    private let context: ResourcePermissionContext
    private var refused: [String: ResourcePermissionDenial] = [:]
    private var used: [String: ResourcePermissionLease] = [:]

    init(store: ResourcePermissionStore, context: ResourcePermissionContext) {
        self.store = store; self.context = context
    }
    var turnIsCurrent: Bool { store.current(context) }

    func hasAccess(to bundleID: String) -> Bool {
        refused[bundleID] == nil && used[bundleID]?.isValid != false && store.allowsApplication(bundleID, context: context)
    }

    func withAccess<T: Sendable>(to target: SceneTarget, admission: NativeDriverAdmission,
                                 targetIsCurrent: @escaping @MainActor @Sendable () -> Bool,
                                 operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withAccess(bundleID: target.bundleID, admission: admission, targetIsCurrent: targetIsCurrent, operation: operation)
    }

    // Closed apps have an installed native bundle identity before a process or
    // window exists. The caller revalidates that identity around launch.
    func withAccess<T: Sendable>(bundleID id: String, admission: NativeDriverAdmission,
                                 targetIsCurrent: @escaping @MainActor @Sendable () -> Bool,
                                 operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard let resource = try? ResourcePermissionResource.application(bundleID: id), targetIsCurrent() else {
            throw ResourcePermissionDenial.invalidRequest
        }
        guard store.current(context) else { throw ResourcePermissionDenial.staleRequest }
        if let denial = refused[id] { throw denial }
        if used[id]?.isValid == false { throw ResourcePermissionDenial.revoked }
        let request = try ResourcePermissionRequest(resources: [resource], context: context, targetIsCurrent: targetIsCurrent)
        let grant: ResourcePermissionLease
        switch await store.request(request) {
        case .applicationGranted(let authority): grant = authority
        case .denied(let denial):
            if denial == .userDeclined || denial == .revoked { refused[id] = denial }
            throw denial
        case .granted: throw ResourcePermissionDenial.invalidRequest
        }
        try Task.checkCancellation()
        guard store.current(context) else { throw ResourcePermissionDenial.staleRequest }
        guard targetIsCurrent() else { throw ResourcePermissionDenial.invalidRequest }
        guard grant.isValid else {
            refused[id] = .revoked; throw ResourcePermissionDenial.revoked
        }
        used[id] = grant
        admission.authorize(grant)
        let work = Task {
            try Task.checkCancellation()
            guard grant.isValid else { throw ResourcePermissionDenial.revoked }
            guard self.store.current(self.context) else { throw ResourcePermissionDenial.staleRequest }
            guard targetIsCurrent() else { throw ResourcePermissionDenial.invalidRequest }
            return try await operation()
        }
        let observer = grant.onInvalidation { work.cancel() }
        defer { grant.removeObserver(observer) }
        do {
            let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            // Do not publish a late capture if consent or this turn ended.
            guard grant.isValid else { throw ResourcePermissionDenial.revoked }
            guard store.current(context) else { throw ResourcePermissionDenial.staleRequest }
            try Task.checkCancellation()
            return result
        } catch {
            if !grant.isValid { throw ResourcePermissionDenial.revoked }
            throw error
        }
    }
}
