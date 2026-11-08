//  Monitor.swift — samples every source and produces one Reading per tick.

import Foundation

struct Reading {
    var coreAverage: Double?      // mean of SoC/CPU die sensors — the headline number
    var corePeak: Double?         // hottest single die sensor
    var gpu: Double?
    var storage: Double?
    var battery: Double?
    var cpuLoad: Double?          // 0...1
    var fans: [FanReading] = []
    var pressure: ThermalPressure = .unknown
    /// Apps ranked by sustained CPU — the closest honest proxy for heat.
    var topApps: [AppLoad] = []
    var sensorCount: Int = 0
    var timestamp = Date()

    var isEmpty: Bool { coreAverage == nil && corePeak == nil }
}

/// Temperature unit for display.
enum TempUnit: String {
    case celsius, fahrenheit

    func convert(_ c: Double) -> Double {
        self == .celsius ? c : c * 9 / 5 + 32
    }

    var suffix: String { self == .celsius ? "°C" : "°F" }
    var shortSuffix: String { "°" }
}

final class Monitor {
    private let sensors = TemperatureSensors()
    private let smc = SMC()
    private let load = CPULoadMonitor()
    private let processes = ProcessSampler()

    /// Rolling history of the headline temperature, newest last.
    private(set) var history: [Double] = []
    let historyLimit = 90

    var sensorsAvailable: Bool { sensors.available }
    var fansAvailable: Bool { smc.isOpen }

    func sample() -> Reading {
        var r = Reading()
        let samples = sensors.sample()
        r.sensorCount = samples.count

        var core: [Double] = [], gpu: [Double] = [], storage: [Double] = [], battery: [Double] = []
        for (name, value) in samples {
            if SensorGroup.isGPU(name) { gpu.append(value) }
            else if SensorGroup.isStorage(name) { storage.append(value) }
            else if SensorGroup.isBattery(name) { battery.append(value) }
            else if SensorGroup.isCore(name) { core.append(value) }
        }

        if !core.isEmpty {
            r.coreAverage = core.reduce(0, +) / Double(core.count)
            r.corePeak = core.max()
        }
        if !gpu.isEmpty { r.gpu = gpu.reduce(0, +) / Double(gpu.count) }
        if !storage.isEmpty { r.storage = storage.max() }
        if !battery.isEmpty { r.battery = battery.reduce(0, +) / Double(battery.count) }

        r.fans = smc.fans()
        r.cpuLoad = load.sample()
        r.topApps = processes.sample()
        r.pressure = ThermalPressure.current

        if let headline = r.coreAverage {
            history.append(headline)
            if history.count > historyLimit { history.removeFirst(history.count - historyLimit) }
        }
        return r
    }
    /// Every raw sensor, newest values, as plain text for the clipboard.
    func rawReport() -> String {
        var lines: [String] = []
        lines.append("Thermo sensor report — \(Date().formatted())")
        lines.append("")
        let samples = sensors.sample().sorted { $0.celsius > $1.celsius }
        lines.append("Temperature sensors (\(samples.count)):")
        for (name, value) in samples {
            lines.append(String(format: "  %-26@ %6.2f C", name as NSString, value))
        }
        let f = smc.fans()
        lines.append("")
        lines.append("Fans (\(f.count)):")
        for fan in f {
            lines.append(String(format: "  Fan %d  %5.0f rpm  (min %.0f / max %.0f)",
                                fan.index + 1, fan.rpm, fan.minRPM, fan.maxRPM))
        }
        lines.append("")
        lines.append("Thermal pressure: \(ThermalPressure.current.label)")
        return lines.joined(separator: "\n")
    }
}
