//  Sensors.swift — temperature sensors via the AppleSensors HID event system.
//  This is a private IOKit interface, resolved at runtime with dlsym so a
//  missing symbol degrades gracefully instead of failing to launch.
//  It needs no root on Apple Silicon.

import Foundation
import IOKit

private typealias EventSystemClient = CFTypeRef
private typealias ServiceClient = CFTypeRef
private typealias HIDEvent = CFTypeRef

private let kAppleSensorsUsagePage = 0xff00
private let kTemperatureUsage      = 5
private let kTemperatureEventType: Int64 = 15
private let kTemperatureField: Int32 = 15 << 16

final class TemperatureSensors {
    private let client: EventSystemClient?
    private var services: [ServiceClient] = []

    private let copyProperty: (@convention(c) (ServiceClient?, CFString?) -> CFTypeRef?)?
    private let copyEvent: (@convention(c) (ServiceClient?, Int64, Int32, Int64) -> HIDEvent?)?
    private let getFloatValue: (@convention(c) (HIDEvent?, Int32) -> Double)?

    /// Sensor display name -> last known reading, rebuilt on every sample.
    private(set) var available = false

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else {
            client = nil; copyProperty = nil; copyEvent = nil; getFloatValue = nil
            return
        }

        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let p = dlsym(handle, name) else { return nil }
            return unsafeBitCast(p, to: type)
        }

        let create = sym("IOHIDEventSystemClientCreate",
                         (@convention(c) (CFAllocator?) -> EventSystemClient?).self)
        let setMatching = sym("IOHIDEventSystemClientSetMatching",
                              (@convention(c) (EventSystemClient?, CFDictionary?) -> Int32).self)
        let copyServices = sym("IOHIDEventSystemClientCopyServices",
                               (@convention(c) (EventSystemClient?) -> CFArray?).self)
        copyProperty = sym("IOHIDServiceClientCopyProperty",
                           (@convention(c) (ServiceClient?, CFString?) -> CFTypeRef?).self)
        copyEvent = sym("IOHIDServiceClientCopyEvent",
                        (@convention(c) (ServiceClient?, Int64, Int32, Int64) -> HIDEvent?).self)
        getFloatValue = sym("IOHIDEventGetFloatValue",
                            (@convention(c) (HIDEvent?, Int32) -> Double).self)

        guard let create, let setMatching, let copyServices,
              copyProperty != nil, copyEvent != nil, getFloatValue != nil,
              let c = create(kCFAllocatorDefault)
        else {
            client = nil
            return
        }

        client = c
        let matching: [String: Any] = [
            "PrimaryUsagePage": kAppleSensorsUsagePage,
            "PrimaryUsage": kTemperatureUsage,
        ]
        _ = setMatching(c, matching as CFDictionary)
        services = (copyServices(c) as? [ServiceClient]) ?? []
        available = !services.isEmpty
    }

    /// One pass over every temperature sensor. Returns name/value pairs.
    func sample() -> [(name: String, celsius: Double)] {
        guard available, let copyProperty, let copyEvent, let getFloatValue else { return [] }
        var out: [(String, Double)] = []
        out.reserveCapacity(services.count)

        for service in services {
            guard let event = copyEvent(service, kTemperatureEventType, 0, 0) else { continue }
            let value = getFloatValue(event, kTemperatureField)
            // Sensors that are powered down report 0 or nonsense; filter hard.
            guard value.isFinite, value > 1, value < 150 else { continue }
            let name = (copyProperty(service, "Product" as CFString) as? String) ?? "unknown"
            out.append((name, value))
        }
        return out
    }
}

/// Groups raw sensor names into the categories the panel shows.
/// Names here are what an Apple Silicon Mac reports (M1/M2/M3 family).
enum SensorGroup {
    /// SoC die + CPU cluster sensors. "PMU tcal" is a calibration reference
    /// that reads several degrees high, so it is deliberately excluded.
    static func isCore(_ name: String) -> Bool {
        if name.contains("tcal") { return false }
        return name.hasPrefix("PMU tdie")
            || name.hasPrefix("PMU TP")
            || name.hasPrefix("PMU tdev")
            || name.contains("SOC MTR")
            || name.hasPrefix("eACC MTR")
            || name.hasPrefix("pACC MTR")
    }

    static func isGPU(_ name: String) -> Bool {
        name.hasPrefix("PMU TG") || name.contains("GPU MTR")
    }

    static func isStorage(_ name: String) -> Bool {
        name.contains("NAND")
    }

    static func isBattery(_ name: String) -> Bool {
        name.contains("gas gauge battery") || name.contains("battery")
    }
}
