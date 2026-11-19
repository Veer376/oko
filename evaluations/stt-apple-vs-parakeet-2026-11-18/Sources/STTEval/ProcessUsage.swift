import Darwin
import Foundation

/// CPU time and memory of one process, from `proc_pid_rusage`. Footprint is
/// Activity Monitor's Memory column; resident also counts mapped model files.
/// Neural Engine and GPU time are not visible here.
public struct ProcessUsage: Sendable {
    public let cpuMs: Double
    public let footprintMB: Double
    public let peakFootprintMB: Double
    public let residentMB: Double

    public static func sample(_ pid: pid_t) -> ProcessUsage? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        // On Apple silicon these times are Mach ticks, not nanoseconds.
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return ProcessUsage(cpuMs: ticks * tickNanoseconds / 1e6,
                            footprintMB: Double(info.ri_phys_footprint) / 1_048_576,
                            peakFootprintMB: Double(info.ri_lifetime_max_phys_footprint) / 1_048_576,
                            residentMB: Double(info.ri_resident_size) / 1_048_576)
    }

    public static func cpuMs(_ pids: [pid_t]) -> [pid_t: Double] {
        Dictionary(uniqueKeysWithValues: pids.compactMap { pid in sample(pid).map { (pid, $0.cpuMs) } })
    }

    /// This user's processes whose executable is named `name`.
    public static func pids(named name: String) -> [pid_t] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var all = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&all, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return all.prefix(max(0, count)).filter { pid in
            guard pid > 0, proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
            let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self).hasSuffix("/" + name)
        }.sorted()
    }

    private static let tickNanoseconds: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom)
    }()
}
