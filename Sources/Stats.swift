//  Stats.swift — CPU load and the OS thermal-pressure level.

import Foundation

/// Rolling CPU utilisation from host_cpu_load_info tick deltas.
final class CPULoadMonitor {
    private var previous: host_cpu_load_info?

    /// 0...1 busy fraction since the previous call, or nil on the first call.
    func sample() -> Double? {
        guard let now = Self.read() else { return nil }
        defer { previous = now }
        guard let prev = previous else { return nil }

        let user   = Double(now.cpu_ticks.0 - prev.cpu_ticks.0)
        let system = Double(now.cpu_ticks.1 - prev.cpu_ticks.1)
        let idle   = Double(now.cpu_ticks.2 - prev.cpu_ticks.2)
        let nice   = Double(now.cpu_ticks.3 - prev.cpu_ticks.3)

        let busy = user + system + nice
        let total = busy + idle
        guard total > 0 else { return nil }
        return min(max(busy / total, 0), 1)
    }

    private static func read() -> host_cpu_load_info? {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size
                                          / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()
        let kr = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        return kr == KERN_SUCCESS ? info : nil
    }
}

enum ThermalPressure {
    case nominal, fair, serious, critical, unknown

    static var current: ThermalPressure {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:  return .nominal
        case .fair:     return .fair
        case .serious:  return .serious
        case .critical: return .critical
        @unknown default: return .unknown
        }
    }

    var label: String {
        switch self {
        case .nominal:  return "Normal"
        case .fair:     return "Warm"
        case .serious:  return "Throttling"
        case .critical: return "Critical"
        case .unknown:  return "Unknown"
        }
    }
}
