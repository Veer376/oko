import AppKit
import Darwin

/// Process birth time shared by invocation capture and computer-use handles.
/// LaunchServices can omit this for login-launched apps, including Finder.
enum NativeProcessIdentity {
    /// The frontmost app with a usable process ID. See `resolved`.
    static var frontmostApplication: NSRunningApplication? { resolved(NSWorkspace.shared.frontmostApplication) }

    /// Some system apps (Preview on macOS 27) are listed by NSWorkspace with process ID -1 while
    /// their real process runs, which defeats accessibility reads, screenshots and identity checks.
    /// The real process is the owner of the front-most on-screen window with the same bundle ID.
    static func resolved(_ app: NSRunningApplication?) -> NSRunningApplication? {
        guard let app, app.processIdentifier <= 0, let bundle = app.bundleIdentifier,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return app }
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? Int32, pid > 0,
                  let owner = NSRunningApplication(processIdentifier: pid), owner.bundleIdentifier == bundle else { continue }
            return owner
        }
        return app
    }

    static func startDate(_ app: NSRunningApplication) -> Date? {
        app.launchDate ?? kernelStartDate(app.processIdentifier)
    }
    static func kernelStartDate(_ pid: Int32) -> Date? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }
}
