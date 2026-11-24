import Darwin
import Foundation

/// One process's memory and energy counters at one moment, read with proc_pid_rusage.
struct ProcessUsage: Codable, Sendable {
    let pid: Int32
    let name: String
    let footprintMB: Double
    let peakFootprintMB: Double
    let cpuSeconds: Double
    let idleWakeups: UInt64
    let interruptWakeups: UInt64
}

/// What a process did between two readings, per second.
struct ProcessActivity: Codable, Sendable {
    let name: String
    let seconds: Double
    let idleWakeupsPerSecond: Double
    let interruptWakeupsPerSecond: Double
    let cpuPercent: Double

    init(from a: ProcessUsage, to b: ProcessUsage, seconds: Double) {
        name = b.name
        self.seconds = seconds
        idleWakeupsPerSecond = Double(b.idleWakeups &- a.idleWakeups) / seconds
        interruptWakeupsPerSecond = Double(b.interruptWakeups &- a.interruptWakeups) / seconds
        cpuPercent = (b.cpuSeconds - a.cpuSeconds) / seconds * 100
    }
}

/// Reads processes' resource use, and finds the WebKit processes working for this one.
enum ProcessProbe {
    static func usage(_ pid: pid_t) -> ProcessUsage? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        let mb = { (bytes: UInt64) in Double(bytes) / 1_048_576 }
        return ProcessUsage(pid: pid, name: name(of: pid), footprintMB: mb(info.ri_phys_footprint),
                            peakFootprintMB: mb(info.ri_lifetime_max_phys_footprint),
                            cpuSeconds: ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9,
                            idleWakeups: info.ri_pkg_idle_wkups, interruptWakeups: info.ri_interrupt_wkups)
    }

    static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        return String(cString: buffer)
    }

    /// WebKit's helper processes (web content, GPU, networking) that macOS holds this process responsible for.
    static func webKitProcesses(of host: pid_t = getpid()) -> [pid_t] {
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return [] }
        let responsible = unsafeBitCast(symbol, to: Responsible.self)
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, count)).filter { pid in
            pid > 0 && name(of: pid).hasPrefix("com.apple.WebKit") && responsible(pid) == host
        }
    }
}
