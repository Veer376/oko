import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

private struct GmailCompose {
    let body: AXUIElement, subject: AXUIElement, saveAndClose: AXUIElement
}

@MainActor extension AXHarness {
    private func gmailLabels(_ element: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { axText(element, $0) }
    }

    private func gmailSearch(_ root: AXUIElement, limit: Int = 6500, matching: (AXUIElement) -> Bool) -> [AXUIElement] {
        var budget = limit
        var result: [AXUIElement] = []
        func visit(_ node: AXUIElement, depth: Int) {
            guard budget > 0 && depth <= 45 else { return }
            budget -= 1
            if matching(node) { result.append(node) }
            for child in axChildren(node) { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return result
    }

    private func gmailRoleAndLabel(_ field: AXUIElement, _ role: String, _ label: String) -> Bool {
        axText(field, kAXRoleAttribute) == role && gmailLabels(field).contains(label)
    }

    private func gmailIsDrafts(_ node: AXUIElement) -> Bool {
        guard axText(node, kAXRoleAttribute) == "AXWebArea" else { return false }
        let raw = axRead(node, "AXURL").0
        let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
        guard url?.scheme == "https", url?.host == "mail.google.com", let fragment = url?.fragment else { return false }
        return fragment == "drafts" || fragment.hasPrefix("drafts?")
    }

    private func gmailForegroundWindow() throws -> (NSRunningApplication, AXUIElement) {
        try require(gmail && sessionConfirmed && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() && CGPreflightPostEventAccess(),
                    "Gmail confirmation or permission gate failed")
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.google.Chrome",
              let window = axElement(axRead(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute).0) else {
            throw HarnessError.stopped("Confirmed Chrome window is no longer frontmost")
        }
        return (app, window)
    }

    private func gmailFrontDrafts() throws -> (AXUIElement, AXUIElement) {
        let (_, window) = try gmailForegroundWindow()
        let roots = gmailSearch(window, limit: 1800) { gmailIsDrafts($0) }
        guard roots.count == 1, let root = roots.first else { throw HarnessError.stopped("Expected one visible Gmail Drafts web area") }
        return (window, root)
    }

    private func gmailCheckWindow(_ window: AXUIElement, root: AXUIElement) throws {
        let (_, front) = try gmailForegroundWindow()
        try require(CFEqual(window, front) && gmailIsDrafts(root), "Gmail Drafts window or page changed")
        var budget = 4500
        try require(findPath(front, root, budget: &budget) != nil, "Gmail Drafts tab is no longer exposed in the confirmed window")
    }

    private func gmailCompose(containing body: AXUIElement, root: AXUIElement) throws -> GmailCompose {
        try require(CFEqual(try requireGmailBody(body), root), "Message Body is not in the verified Drafts page")
        var node = body
        var subjects: [AXUIElement] = [], closes: [AXUIElement] = []
        for _ in 0..<32 {
            guard let parent = axElement(axRead(node, kAXParentAttribute).0), !CFEqual(parent, root) else { break }
            for sibling in axChildren(parent) where !CFEqual(sibling, node) {
                for control in gmailSearch(sibling, limit: 900, matching: { candidate in
                    gmailRoleAndLabel(candidate, "AXTextField", "Subject") || gmailRoleAndLabel(candidate, "AXButton", "Save & close")
                }) {
                    if axText(control, kAXRoleAttribute) == "AXTextField" { subjects.append(control) }
                    else { closes.append(control) }
                }
            }
            if subjects.count == 1, closes.count == 1 {
                return GmailCompose(body: body, subject: subjects[0], saveAndClose: closes[0])
            }
            if subjects.count > 1 || closes.count > 1 { break }
            node = parent
        }
        throw HarnessError.stopped("Could not uniquely pair the body with its Subject and Save & close controls")
    }

    private func gmailBodies(_ root: AXUIElement) -> [AXUIElement] {
        gmailSearch(root) { gmailRoleAndLabel($0, "AXTextArea", "Message Body") }
    }

    func gmailDraftsStatus() throws -> [String: Any] {
        let (_, root) = try gmailFrontDrafts()
        let bodies = gmailBodies(root)
        var state: [String: Any] = ["stage": "gmail_drafts_status", "composeCount": bodies.count]
        if bodies.count == 1 {
            let compose = try gmailCompose(containing: bodies[0], root: root)
            let subject = axText(compose.subject, kAXValueAttribute)
            state["subjectEmpty"] = subject == ""
            state["hasTestSubjectShape"] = subject.map { isGmailTestSubject($0) } ?? false
            state["bodyEmpty"] = try safeValue(compose.body).isEmpty
            state["subjectFocused"] = isFocused(compose.subject)
            state["bodyFocused"] = isFocused(compose.body)
        }
        return state
    }

    private func isGmailTestSubject(_ subject: String) -> Bool {
        subject.hasPrefix("OKO-7F3A-") && subject.hasSuffix(" test draft") &&
            UUID(uuidString: String(subject.dropFirst(9).dropLast(11))) != nil
    }

    private func gmailFocus(_ field: AXUIElement, window: AXUIElement, root: AXUIElement) async throws {
        try gmailCheckWindow(window, root: root)
        let error = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        try require(error == .success, "Gmail editor focus was refused: \(error.rawValue)")
        for _ in 0..<15 {
            if isFocused(field) { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw HarnessError.stopped("Gmail editor did not receive focus")
    }

    private func gmailPress(_ button: AXUIElement, label: String, window: AXUIElement, root: AXUIElement) throws {
        try gmailCheckWindow(window, root: root)
        try require(gmailRoleAndLabel(button, "AXButton", label), "Gmail navigation control changed identity")
        try require(["Compose", "Save & close"].contains(label), "Gmail navigation action refused")
        let error = AXUIElementPerformAction(button, kAXPressAction as CFString)
        try require(error == .success, "Gmail \(label) refused: \(error.rawValue)")
    }

    private func gmailNewCompose(window: AXUIElement, root: AXUIElement, allowConfirmedExisting: Bool,
                                 allowInterruptedSetup: Bool) async throws -> (GmailCompose, Bool, String?) {
        try gmailCheckWindow(window, root: root)
        var bodies = gmailBodies(root)
        if !bodies.isEmpty {
            try require(bodies.count == 1 && (allowConfirmedExisting || allowInterruptedSetup), "A different compose window is open; no draft changed")
            let compose = try gmailCompose(containing: bodies[0], root: root)
            let subject = axText(compose.subject, kAXValueAttribute)
            try require(try safeValue(compose.body).isEmpty, "Confirmed draft is not empty")
            if allowConfirmedExisting && subject == "" && isFocused(compose.body) { return (compose, false, nil) }
            if allowInterruptedSetup, let subject, isGmailTestSubject(subject), isFocused(compose.subject) {
                let id = String(subject.dropLast(11))
                try require(!FileManager.default.fileExists(atPath: output.appendingPathComponent("pending/" + id + ".json").path),
                            "Interrupted test draft already has insertion evidence; do not replay")
                return (compose, false, id)
            }
            throw HarnessError.stopped("Confirmed draft does not match an untouched test setup")
        }
        let buttons = gmailSearch(root) { gmailRoleAndLabel($0, "AXButton", "Compose") }
        guard buttons.count == 1, let button = buttons.first else { throw HarnessError.stopped("Cannot uniquely locate Gmail Compose") }
        try gmailPress(button, label: "Compose", window: window, root: root)
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(120))
            try gmailCheckWindow(window, root: root)
            bodies = gmailBodies(root)
            if !bodies.isEmpty { break }
        }
        try require(bodies.count == 1, "Compose did not create exactly one message body")
        let compose = try gmailCompose(containing: bodies[0], root: root)
        try require(try safeValue(compose.body).isEmpty && axText(compose.subject, kAXValueAttribute) == "", "New compose has existing text or a signature")
        return (compose, true, nil)
    }

    private func gmailDraftMatches(_ root: AXUIElement, subject: String) -> [AXUIElement] {
        gmailSearch(root) { node in
            let role = axText(node, kAXRoleAttribute) ?? ""
            return ["AXStaticText", "AXLink", "AXCell"].contains(role) &&
                (gmailLabels(node).contains(subject) || axText(node, kAXValueAttribute) == subject)
        }
    }

    private func gmailOpenDraft(_ subject: String, window: AXUIElement, root: AXUIElement) async throws -> GmailCompose {
        var matches: [AXUIElement] = []
        for _ in 0..<18 {
            try await Task.sleep(for: .milliseconds(180))
            try gmailCheckWindow(window, root: root)
            matches = gmailDraftMatches(root, subject: subject)
            if !matches.isEmpty { break }
        }
        try require(gmailBodies(root).isEmpty, "Compose did not close before searching Drafts")
        guard !matches.isEmpty else { throw HarnessError.stopped("The exact synthetic subject did not appear in Drafts") }

        var candidates: [AXUIElement] = []
        var safeRoles = Set<String>()
        for match in matches {
            var node = match
            for _ in 0..<10 {
                let role = axText(node, kAXRoleAttribute) ?? ""
                safeRoles.insert(role)
                if ["AXLink", "AXRow", "AXCell", "AXStaticText", "AXGroup"].contains(role) {
                    var actions: CFArray?
                    if AXUIElementCopyActionNames(node, &actions) == .success,
                       (actions as? [String])?.contains(kAXPressAction) == true {
                        if !candidates.contains(where: { CFEqual($0, node) }) { candidates.append(node) }
                        break
                    }
                }
                if role == "AXRow" || CFEqual(node, root) { break }
                guard let parent = axElement(axRead(node, kAXParentAttribute).0) else { break }
                node = parent
            }
        }
        guard candidates.count == 1, let target = candidates.first else {
            throw HarnessError.stopped("Synthetic Drafts row has \(candidates.count) unique AXPress targets; roles \(safeRoles.sorted().joined(separator: ","))")
        }
        try gmailCheckWindow(window, root: root)
        let error = AXUIElementPerformAction(target, kAXPressAction as CFString)
        try require(error == .success, "Exact Gmail Drafts row AXPress refused: \(error.rawValue)")
        var bodies: [AXUIElement] = []
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(150))
            try gmailCheckWindow(window, root: root)
            bodies = gmailBodies(root)
            if !bodies.isEmpty { break }
        }
        try require(bodies.count == 1, "Drafts action did not open exactly one body")
        let reopened = try gmailCompose(containing: bodies[0], root: root)
        try require(axText(reopened.subject, kAXValueAttribute) == subject, "Reopened draft subject does not match our test draft")
        try await gmailFocus(reopened.body, window: window, root: root)
        return reopened
    }

    func gmailFinishReopened(_ id: String) async throws -> [String: Any] {
        _ = try gmailPending(id)
        let (window, root) = try gmailFrontDrafts()
        let bodies = gmailBodies(root)
        try require(bodies.count == 1, "Expected exactly one reopened synthetic draft")
        let compose = try gmailCompose(containing: bodies[0], root: root)
        let subject = id + " test draft"
        try require(axText(compose.subject, kAXValueAttribute) == subject, "The reopened subject does not identify this attempt")
        try await gmailFocus(compose.body, window: window, root: root)
        let result = try await recordGmailReopen(id: id, evidence: "Recovered the already reopened Drafts editor by exact synthetic subject after a read-back mismatch; insertion was not repeated")
        try require(axText(compose.subject, kAXValueAttribute) == subject, "Test draft changed before Save & close")
        try gmailPress(compose.saveAndClose, label: "Save & close", window: window, root: root)
        return result
    }

    func gmailCheckSavedRendering(_ id: String) async throws -> [String: Any] {
        try require(id.hasPrefix("OKO-7F3A-") && UUID(uuidString: String(id.dropFirst(9))) != nil, "Synthetic Gmail attempt ID required")
        let file = output.appendingPathComponent("pending/" + id + ".json")
        guard let record = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              record["surface"] as? String == "gmail", record["id"] as? String == id,
              record["operation"] as? String == "O3", record["textCase"] as? String == "T2",
              let expected = record["expected"] as? String else { throw HarnessError.stopped("Expected reviewed synthetic Gmail T2 replace-all attempt") }
        let (window, root) = try gmailFrontDrafts()
        let subject = id + " test draft"
        let reopened = try await gmailOpenDraft(subject, window: window, root: root)
        let (field, front, app, manual) = try frontField()
        try require(CFEqual(field, reopened.body) && CFEqual(front, window), "Saved-render check lost its exact draft")
        let raw = axRead(field, kAXValueAttribute)
        var result: [String: Any] = ["stage": "gmail_saved_rendering", "id": id, "readError": axCode(raw.1)]
        if let actual = raw.0 as? String {
            let verifiedSynthetic = actual == expected || actual == expected.replacingOccurrences(of: "🧪", with: "\n\n")
            result["exactAXMatch"] = actual == expected
            result["equalsExpectedWithEmojiAsLineFeeds"] = actual == expected.replacingOccurrences(of: "🧪", with: "\n\n")
            if verifiedSynthetic {
                do {
                    let target = try captureTarget(field: field, window: front, app: app, manual: manual, value: actual, expectedRange: nil)
                    result["screenshot"] = try await screenshot(target, name: id + "-saved-rendering")
                } catch { result["screenshotError"] = String(describing: error) }
            } else {
                result["difference"] = safeTextDifference(actual: actual, expected: expected)
            }
        }
        try require(axText(reopened.subject, kAXValueAttribute) == subject, "Verified draft changed before closing")
        try gmailPress(reopened.saveAndClose, label: "Save & close", window: window, root: root)
        return result
    }

    func gmailAutoBatch(_ request: [String: Any]) async throws -> [String: Any] {
        guard let steps = request["steps"] as? [[String: Any]], (1...12).contains(steps.count),
              steps.allSatisfy({ $0["situation"] as? String == "F" }) else {
            throw HarnessError.stopped("Gmail batch needs 1–12 explicit foreground trials")
        }
        let (window, root) = try gmailFrontDrafts()
        var ids: [String] = []
        for (index, step) in steps.enumerated() {
            let (compose, created, resumedID) = try await gmailNewCompose(window: window, root: root,
                allowConfirmedExisting: index == 0 && request["useConfirmedEmptyDraft"] as? Bool == true,
                allowInterruptedSetup: index == 0 && request["resumeInterruptedSetup"] as? Bool == true)
            let plan = try resumedID.map { try makePlan(step, id: $0) } ?? makePlan(step)
            let subject = plan.id + " test draft"
            if resumedID == nil {
                try await gmailFocus(compose.subject, window: window, root: root)
                try require(isFocused(compose.subject) && axText(compose.subject, kAXValueAttribute) == "", "New Gmail subject is no longer empty and focused")
                let (app, _) = try gmailForegroundWindow()
                for character in subject {
                    try require(isFocused(compose.subject), "Focus changed while tagging the test subject")
                    try keyPair(code: 0, text: String(character), pid: app.processIdentifier)
                    try await Task.sleep(for: .milliseconds(4))
                }
                for _ in 0..<12 {
                    if axText(compose.subject, kAXValueAttribute) == subject { break }
                    try await Task.sleep(for: .milliseconds(40))
                }
            }
            try require(axText(compose.subject, kAXValueAttribute) == subject, "Synthetic subject did not round-trip")
            try await gmailFocus(compose.body, window: window, root: root)
            _ = try await prepare(step, planned: plan)
            setupEvidence["gmailSubjectSetup"] = resumedID == nil ? "Process-targeted Unicode events" : "Reused the interrupted setup's exact synthetic subject; body still empty"
            if created { setupEvidence["freshField"] = "Opened a new Gmail composer on the user-confirmed Drafts page; verified empty body" }
            _ = try capture()
            _ = try await insert()
            ids.append(plan.id)
            try require(isFocused(compose.body) && axText(compose.subject, kAXValueAttribute) == subject,
                        "Synthetic compose identity changed after insertion")
            // Allow Gmail to autosave before closing. Model verification follows
            // the exact synthetic subject, independent of its body content.
            try await Task.sleep(for: .milliseconds(550))
            try require(axText(compose.subject, kAXValueAttribute) == subject, "Synthetic subject changed before Save & close")
            try gmailPress(compose.saveAndClose, label: "Save & close", window: window, root: root)
            let reopened = try await gmailOpenDraft(subject, window: window, root: root)
            _ = try await recordGmailReopen(id: plan.id, evidence: "Saved with Gmail Save & close and reopened from Drafts using the exact synthetic subject")
            try require(axText(reopened.subject, kAXValueAttribute) == subject, "Reopened test draft changed before Save & close")
            try gmailPress(reopened.saveAndClose, label: "Save & close", window: window, root: root)
            for _ in 0..<12 {
                try await Task.sleep(for: .milliseconds(100))
                if gmailBodies(root).isEmpty { break }
            }
            try require(gmailBodies(root).isEmpty, "Final Save & close did not close the test draft")
        }
        return ["stage": "gmail_batch_awaiting_visual_review", "ids": ids]
    }
}
