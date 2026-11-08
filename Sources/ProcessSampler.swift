//  ProcessSampler.swift — which apps are working the SoC hardest.
//
//  IMPORTANT: macOS exposes no per-application thermal attribution. Nothing
//  can tell you "Chrome produced 12 degrees". What drives SoC temperature on
//  a laptop is overwhelmingly sustained CPU work, so this ranks apps by
//  sustained CPU and says so plainly rather than inventing a heat figure.
//
//  CPU time comes from proc_pid_rusage, which needs no privileges for the
//  current user's processes. Two traps worth knowing:
//
//  1. ri_user_time / ri_system_time are documented as nanoseconds but are
//     actually MACH TICKS. Measured against a busy-spun thread, treating
//     them as nanoseconds under-reports by the timebase factor (42x on this
//     M1 Pro). They must be scaled by mach_timebase_info.
//  2. rusage_info_t is `void *`, so the C API takes the address of the
//     STRUCT cast to a pointer-to-pointer. Passing the address of a separate
//     pointer variable corrupts the stack and crashes.

import Darwin
import Foundation

struct AppLoad {
    let name: String
    /// Sustained CPU in cores (1.0 == one core fully busy).
    let cores: Double
    /// Share of the machine's total CPU capacity, 0...1.
    let shareOfMachine: Double
    /// True for real applications (a .app bundle). System daemons like
    /// `bird` or `swcd` are false — they burn CPU but cannot be quit, so
    /// the UI must never advise quitting them.
    let isApp: Bool
}

final class ProcessSampler {
    private var previousTicks: [pid_t: UInt64] = [:]
    private var nameCache: [pid_t: String] = [:]
    private var smoothed: [String: Double] = [:]
    private var isAppByName: [String: Bool] = [:]
    private var lastSample = Date()
    private let nsPerTick: Double
    private let coreCount: Double

    /// Seconds of history the rolling average represents. Sustained load is
    /// what heats the chip; a one-second spike does not.
    private let window: Double = 60

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        nsPerTick = Double(tb.numer) / Double(tb.denom)
        coreCount = Double(max(1, ProcessInfo.processInfo.processorCount))
    }

    /// Top apps by sustained CPU, highest first.
    func sample(limit: Int = 4) -> [AppLoad] {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSample)
        guard elapsed > 0.05 else { return current(limit: limit) }
        lastSample = now

        let pids = Self.allPIDs()
        var currentTicks: [pid_t: UInt64] = [:]
        currentTicks.reserveCapacity(pids.count)
        var byApp: [String: Double] = [:]

        for pid in pids {
            guard let ticks = Self.cpuTicks(pid) else { continue }
            currentTicks[pid] = ticks
            guard let before = previousTicks[pid], ticks > before else { continue }

            let seconds = Double(ticks - before) * nsPerTick / 1e9
            let cores = seconds / elapsed
            guard cores > 0.0005 else { continue }

            let name: String
            if let cached = nameCache[pid] {
                name = cached
            } else {
                let resolved = Self.appName(pid)
                nameCache[pid] = resolved.name
                isAppByName[resolved.name] = resolved.isApp
                name = resolved.name
            }
            byApp[name, default: 0] += cores
        }

        previousTicks = currentTicks
        nameCache = nameCache.filter { currentTicks[$0.key] != nil }

        // Exponential moving average so the list is stable enough to read.
        let alpha = min(1.0, elapsed / window)
        for (name, cores) in byApp {
            smoothed[name] = (smoothed[name] ?? cores) * (1 - alpha) + cores * alpha
        }
        for name in smoothed.keys where byApp[name] == nil {
            let decayed = (smoothed[name] ?? 0) * (1 - alpha)
            if decayed < 0.004 { smoothed.removeValue(forKey: name) }
            else { smoothed[name] = decayed }
        }

        return current(limit: limit)
    }

    private func current(limit: Int) -> [AppLoad] {
        smoothed
            .filter { $0.value >= 0.01 }          // below 1% of a core is noise
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { AppLoad(name: $0.key, cores: $0.value,
                           shareOfMachine: min($0.value / coreCount, 1),
                           isApp: isAppByName[$0.key] ?? false) }
    }

    // MARK: Process enumeration

    private static func allPIDs() -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size)
        let written = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, size)
        guard written > 0 else { return [] }
        return pids.filter { $0 > 0 }
    }

    private static func cpuTicks(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer -> Int32 in
            // void* API: hand it the struct's own address, rebound.
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard result == 0 else { return nil }   // other users' processes: denied
        return info.ri_user_time &+ info.ri_system_time
    }

    /// Resolves a pid to the app a user would recognise. Helper processes are
    /// folded into their parent bundle by taking the OUTERMOST ".app" in the
    /// path, so the dozens of "Google Chrome Helper" processes report as
    /// "Google Chrome" rather than burying the real total.
    private static func appName(_ pid: pid_t) -> (name: String, isApp: Bool) {
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            let path = String(cString: buffer)
            if let range = path.range(of: ".app/") {
                if let bundle = path[path.startIndex ..< range.lowerBound]
                    .components(separatedBy: "/").last, !bundle.isEmpty {
                    return (bundle, true)
                }
            }
            if let last = path.components(separatedBy: "/").last, !last.isEmpty {
                return (last, false)
            }
        }
        var name = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &name, UInt32(name.count)) > 0 {
            let s = String(cString: name)
            if !s.isEmpty { return (s, false) }
        }
        return ("pid \(pid)", false)
    }
}
