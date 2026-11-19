import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import Oko

/// The Debug test host has no chat. Present the same card as the notch/panel
/// against a temporary grant store; never load or modify the user's grants.
@MainActor
final class ComputerUseConsentPanel {
    let store: ResourcePermissionStore
    let context = ResourcePermissionContext(conversationID: UUID(), runID: UUID(), threadID: "debug",
                                           turnID: UUID().uuidString, connectionID: UUID())
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("oko-cua-consent-\(UUID())")
    private let panel: NSPanel
    private(set) var cards: [PendingResourcePermission] = []
    var access: ComputerUseAppAccess { .init(store: store, context: context) }
    init() {
        store = .init(storageURL: root.appendingPathComponent("grants.json"))
        panel = NSPanel(contentRect: .init(x: 32, y: 48, width: 460, height: 215),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Oko permission fixture \(UUID())"
        panel.isReleasedWhenClosed = false; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllApplications, .moveToActiveSpace, .ignoresCycle]
        store.isContextCurrent = { [context] in $0 == context }
        store.onChange = { [weak self] in self?.present() }
    }
    private func present() {
        guard let request = store.pending.last else { panel.orderOut(nil); panel.contentView = nil; return }
        guard cards.last?.id != request.id else { return }
        cards.append(request)
        panel.contentView = NSHostingView(rootView: InteractionRequestCard(store: store.interactions, id: request.id,
            permissionDecision: { [weak store] in store?.resolve($0, decision: $1) }).padding(12))
        panel.orderFrontRegardless()
    }
    func close() {
        store.isContextCurrent = { _ in false }; store.cancel(); store.onChange = nil
        panel.close(); try? FileManager.default.removeItem(at: root)
    }

    /// Opt-in fixture only: inspect all three actual button labels, then press
    /// This chat once, on our own uniquely named card for the expected bundle.
    func allowFixtureApp(_ bundleID: String) async throws {
        let title = panel.title, pid = ProcessInfo.processInfo.processIdentifier
        for _ in 0..<120 {
            if let card = store.pending.last {
                guard card.detail.hasSuffix(" · " + bundleID) else { throw ResourcePermissionError.invalidRequest }
                // Self-AX invokes SwiftUI's action synchronously on this thread.
                // Keep the actual button press on the main actor.
                if try Self.pressFixtureButton(pid: pid, title: title) { return }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTFail("Expected app permission card with three accessible decisions")
        throw ComputerUseProcessFailure.timedOut
    }
    private static func pressFixtureButton(pid: Int32, title: String) throws -> Bool {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        let app = AXUIElementCreateApplication(pid)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
              let window = windows.first(where: { attribute($0, kAXTitleAttribute) as? String == title }) else { return false }
        var buttons: [String: AXUIElement] = [:]
        func collect(_ node: AXUIElement, _ depth: Int) {
            guard depth < 20 else { return }
            if attribute(node, kAXRoleAttribute) as? String == kAXButtonRole {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
                    if let label = attribute(node, key) as? String { buttons[label] = node }
                }
            }
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { collect(child, depth + 1) }
        }
        collect(window, 0)
        guard buttons["Not now"] != nil, buttons["Always"] != nil, let approve = buttons["This chat"] else { return false }
        guard AXUIElementPerformAction(approve, kAXPressAction as CFString) == .success else {
            throw ComputerUseProcessFailure.unavailable // Never retry a press with an uncertain effect.
        }
        return true
    }
}
