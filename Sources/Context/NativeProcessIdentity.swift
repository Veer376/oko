import AppKit
import Darwin

/// Process birth time shared by invocation capture and computer-use handles.
/// LaunchServices can omit this for login-launched apps, including Finder.
enum NativeProcessIdentity {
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
