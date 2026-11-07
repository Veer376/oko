import AppKit
import ApplicationServices
import Foundation

// A read-only, bounded native AX probe. It runs only when Chrome itself is
// foreground, returns the URL of the focused Chrome window's selected document,
// and never requests focus, grants permissions or accesses Chrome profiles.
// Its stdout is an explicitly requested tool result, not a diagnostic log.
struct ForegroundTab: Encodable {
    let pid: Int32
    let url: String
    let title: String
}

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

func text(_ value: CFTypeRef?) -> String? {
    if let value = value as? String { return value }
    if let url = value as? URL { return url.absoluteString }
    return nil
}

func currentPageURL(in window: AXUIElement) -> String? {
    // Chrome exposes the active document URL on its window's content group.
    // Never recursively search into inactive tab pages or web content.
    let children = attribute(window, kAXChildrenAttribute as String) as? [AXUIElement] ?? []
    for child in children.prefix(16) {
        guard text(attribute(child, kAXRoleAttribute as String)) == kAXGroupRole as String else { continue }
        if let url = text(attribute(child, kAXURLAttribute as String)), !url.isEmpty { return url }
        let grandchildren = attribute(child, kAXChildrenAttribute as String) as? [AXUIElement] ?? []
        for grandchild in grandchildren.prefix(12) {
            if let url = text(attribute(grandchild, kAXURLAttribute as String)), !url.isEmpty { return url }
        }
    }
    return nil
}

func probe() throws -> ForegroundTab {
    enum Failure: String, Error {
        case chromeNotForeground, chromeWindowUnavailable, urlUnavailable, unsupportedURL
    }
    guard let app = NSWorkspace.shared.frontmostApplication,
          app.bundleIdentifier == "com.google.Chrome", !app.isTerminated else {
        throw Failure.chromeNotForeground
    }
    let process = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(process, 0.35)
    guard let rawWindow = attribute(process, kAXFocusedWindowAttribute as String),
          CFGetTypeID(rawWindow) == AXUIElementGetTypeID() else {
        throw Failure.chromeWindowUnavailable
    }
    let window = rawWindow as! AXUIElement
    guard let rawURL = currentPageURL(in: window), let url = URL(string: rawURL) else {
        throw Failure.urlUnavailable
    }
    guard url.scheme == "https" || url.scheme == "http", url.host != nil else {
        throw Failure.unsupportedURL
    }
    return ForegroundTab(pid: app.processIdentifier, url: url.absoluteString,
                         title: text(attribute(window, kAXTitleAttribute as String)) ?? "")
}

do {
    let result = try probe()
    let json = try JSONEncoder().encode(result)
    FileHandle.standardOutput.write(json)
} catch {
    // No page titles, URLs, diagnostic payloads or private page content in
    // failure output. Callers fail closed and must not select another tab.
    let reason = String(describing: error)
    let safe = ["chromeNotForeground", "chromeWindowUnavailable", "urlUnavailable", "unsupportedURL"]
    let code = safe.contains(reason) ? reason : "foregroundTabUnavailable"
    FileHandle.standardError.write(Data(code.utf8))
    exit(2)
}
