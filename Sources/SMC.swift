//  SMC.swift — unprivileged AppleSMC access (fan RPM).
//  The IOConnectCallStructMethod struct MUST be exactly 80 bytes or the
//  kernel rejects every call with kIOReturnBadArgument. Swift packs trailing
//  padding differently from C, so the pad fields below are load-bearing.

import Foundation
import IOKit

struct SMCVers {
    var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

struct SMCPLimit {
    var version: UInt16 = 0, length: UInt16 = 0
    var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0
}

struct SMCKeyInfo {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var pad0: UInt8 = 0, pad1: UInt8 = 0, pad2: UInt8 = 0   // keep stride at 12
}

struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCVers()
    var pLimitData = SMCPLimit()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var pad: UInt8 = 0                                       // keep data32 aligned
    var data32: UInt32 = 0
    var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
        (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
         0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

/// Reads fan data from the SMC. Requires no elevated privileges.
final class SMC {
    private var connection: io_connect_t = 0
    private(set) var isOpen = false

    private enum Cmd: UInt8 {
        case readBytes   = 5
        case readIndex   = 8
        case readKeyInfo = 9
    }

    init() { open() }
    deinit { close() }

    private func open() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess
        else { return }
        isOpen = true
        precondition(MemoryLayout<SMCKeyData>.stride == 80,
                     "SMCKeyData must be 80 bytes; got \(MemoryLayout<SMCKeyData>.stride)")
    }

    private func close() {
        if isOpen { IOServiceClose(connection); isOpen = false }
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for c in s.utf8 { r = (r << 8) | UInt32(c) }
        return r
    }

    private func call(_ input: inout SMCKeyData) -> (kern_return_t, SMCKeyData) {
        var output = SMCKeyData()
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(connection, 2, &input,
                                          MemoryLayout<SMCKeyData>.stride,
                                          &output, &outputSize)
        return (kr, output)
    }

    /// Raw read: returns the SMC data type (trimmed) and payload bytes.
    func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        guard isOpen else { return nil }

        var info = SMCKeyData()
        info.key = Self.fourCC(key)
        info.data8 = Cmd.readKeyInfo.rawValue
        let (kr1, infoOut) = call(&info)
        guard kr1 == kIOReturnSuccess, infoOut.result == 0 else { return nil }

        var read = SMCKeyData()
        read.key = Self.fourCC(key)
        read.data8 = Cmd.readBytes.rawValue
        read.keyInfo.dataSize = infoOut.keyInfo.dataSize
        let (kr2, readOut) = call(&read)
        guard kr2 == kIOReturnSuccess, readOut.result == 0 else { return nil }

        var be = infoOut.keyInfo.dataType.bigEndian
        // SMC types are 4 chars, often space-padded ("flt "). Trim or comparisons fail.
        let rawType = String(bytes: withUnsafeBytes(of: &be) { Array($0) }.filter { $0 != 0 },
                             encoding: .ascii) ?? ""
        let type = rawType.trimmingCharacters(in: .whitespaces)

        let all = withUnsafeBytes(of: readOut.bytes) { Array($0) }
        return (type, Array(all.prefix(Int(infoOut.keyInfo.dataSize))))
    }

    /// Decodes the numeric SMC encodings we care about.
    func readValue(_ key: String) -> Double? {
        guard let (type, b) = read(key) else { return nil }
        switch type {
        case "flt" where b.count >= 4:
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            let f = Float(bitPattern: bits)
            return f.isFinite ? Double(f) : nil
        case "fpe2" where b.count >= 2:
            return Double((UInt16(b[0]) << 8 | UInt16(b[1])) >> 2)
        case "ui8", "ui16", "ui32":
            guard !b.isEmpty else { return nil }
            var v: UInt64 = 0
            for byte in b { v = (v << 8) | UInt64(byte) }
            return Double(v)
        case "sp78" where b.count >= 2:
            return Double(Int8(bitPattern: b[0])) + Double(b[1]) / 256.0
        default:
            return nil
        }
    }

    /// Current fans: actual RPM plus the SMC's own min/max for that fan.
    func fans() -> [FanReading] {
        guard isOpen, let count = readValue("FNum"), count > 0 else { return [] }
        var result: [FanReading] = []
        for i in 0 ..< Int(count) {
            guard let rpm = readValue("F\(i)Ac") else { continue }
            let minRPM = readValue("F\(i)Mn") ?? 0
            let maxRPM = readValue("F\(i)Mx") ?? 0
            result.append(FanReading(index: i, rpm: rpm, minRPM: minRPM, maxRPM: maxRPM))
        }
        return result
    }
}

struct FanReading {
    let index: Int
    let rpm: Double
    let minRPM: Double
    let maxRPM: Double

    /// 0...1 within the fan's usable range, for the bar in the panel.
    var fraction: Double {
        guard maxRPM > minRPM else { return 0 }
        return min(max((rpm - minRPM) / (maxRPM - minRPM), 0), 1)
    }
}
