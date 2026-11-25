import AppKit
import Darwin

/// Process birth time shared by invocation capture and computer-use handles.
/// LaunchServices can omit this for login-launched apps, including Finder.
enum NativeProcessIdentity {
    /// The frontmost app's real process ID. See `processID`.
    static var frontmostProcessID: pid_t? { NSWorkspace.shared.frontmostApplication.flatMap(processID) }

    /// Some system apps (Preview on macOS 27) report process ID -1 through NSRunningApplication,
    /// even when looked up by their real ID, while the process runs. Accessibility reads,
    /// screenshots and identity checks need the real one: the owner of the front-most on-screen
    /// window with the same bundle ID. Nil when neither is known.
    static func processID(_ app: NSRunningApplication) -> pid_t? {
        if app.processIdentifier > 0 { return app.processIdentifier }
        guard let bundle = app.bundleIdentifier,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? Int32, pid > 0,
                  NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundle else { continue }
            return pid
        }
        return nil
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
