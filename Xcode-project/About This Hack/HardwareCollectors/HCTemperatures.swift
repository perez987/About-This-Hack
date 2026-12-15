//
//  HCTemperatures.swift
//  About This Hack
//
//  Temperature sensors for the Temperatures tab, adapted from the thermal
//  reader of the upstream AboutThisMac project (iTGower), temperatures only.
//
//  - Intel Macs and Hackintoshes: AppleSMC keys (VirtualSMC + SMCProcessor,
//    SMCRadeonSensors… or FakeSMC on Hackintoshes), then the HID sensors, the
//    GPU's PerformanceStatistics and the NVMe SMART data as fallbacks.
//  - Apple Silicon: the HID temperature sensors (IOHIDEventSystemClient).
//
//  Reading takes a few milliseconds but must stay off the main thread.
//

import Foundation
import IOKit

// MARK: - Model

enum TemperatureSensorKind: String, CaseIterable, Sendable {
    case cpu, gpu, ssd, ram, wifi, battery, airflow

    var titleKey: String {
        "temperatures.sensor.\(rawValue)"
    }

    var systemImage: String {
        switch self {
        case .cpu: "cpu.fill"
        case .gpu: "square.grid.3x3.fill"
        case .ssd: "internaldrive"
        case .ram: "memorychip"
        case .wifi: "wifi"
        case .battery: "battery.75percent"
        case .airflow: "wind"
        }
    }
}

struct TemperatureReading: Identifiable, Equatable, Sendable {
    let kind: TemperatureSensorKind
    let celsius: Double

    var id: String {
        kind.rawValue
    }
}

// MARK: - Reader

enum HCTemperatures {
    /// Current readings, in display order, sensors that report nothing left out.
    static func read() -> [TemperatureReading] {
        #if arch(arm64)
            let values = readHID()
        #else
            let values = readIntel()
        #endif
        return TemperatureSensorKind.allCases.compactMap { kind in
            guard let value = values[kind], value > 0.1 else { return nil }
            return TemperatureReading(kind: kind, celsius: value)
        }
    }

    // MARK: Intel / Hackintosh (SMC)

    #if !arch(arm64)
        private static func readIntel() -> [TemperatureSensorKind: Double] {
            let hid = readHID()
            var result: [TemperatureSensorKind: Double] = [:]

            if let smc = SMCConnection() {
                result[.cpu] = smc.firstValid(
                    ["TC0P", "TC0D", "TC0E", "TC0F", "TC0C", "TCXC", "TC1C"], 10...130
                )
                result[.gpu] = smc.firstValid(
                    ["TG0D", "TG0P", "TGDD", "TCGC", "IG0R", "TG1D"], 10...130
                )
                result[.ssd] = smc.firstValid(["TH0P", "TH0A", "TH0B", "TH0C", "TH1P"], 10...110)
                result[.ram] = smc.firstValid(["TM0P", "TM0S", "TM1P", "TM1S", "Tm0P"], 10...110)
                result[.wifi] = smc.firstValid(["TW0P", "TW0S"], 10...110)
                result[.battery] = smc.firstValid(["TB1T", "TB2T", "TB0T"], 10...80)
                result[.airflow] = smc.firstValid(["TA0P", "TA1P", "Ts0P", "Ts1P"], 10...100)
            }

            for kind in TemperatureSensorKind.allCases where (result[kind] ?? 0) <= 0 {
                result[kind] = hid[kind]
            }
            if (result[.gpu] ?? 0) <= 0 {
                result[.gpu] = acceleratorTemperature()
            }
            if (result[.ssd] ?? 0) <= 0 {
                result[.ssd] = nvmeTemperature()
            }
            return result
        }

        /// Highest temperature reported in the PerformanceStatistics of an
        /// IOAccelerator (AMD GPUs, with or without WhateverGreen).
        private static func acceleratorTemperature() -> Double? {
            var maxTemp = 0.0
            forEachService("IOAccelerator") { entry in
                guard
                    let stats = IORegistryEntryCreateCFProperty(
                        entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
                    )?.takeRetainedValue() as? [String: Any]
                else { return }
                for key in ["Temperature(C)", "GPU Core Temperature", "Die Temperature"] {
                    if let value = (stats[key] as? NSNumber)?.doubleValue, value > 10, value < 130 {
                        maxTemp = max(maxTemp, value)
                    }
                }
            }
            return maxTemp > 0 ? maxTemp : nil
        }

        /// Temperature from the NVMe SMART log, when a driver publishes it.
        private static func nvmeTemperature() -> Double? {
            var maxTemp = 0.0
            forEachService("IOBlockStorageDevice") { entry in
                guard
                    let data = IORegistryEntrySearchCFProperty(
                        entry, kIOServicePlane, "NVMeSMARTData" as CFString, kCFAllocatorDefault,
                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
                    ) as? Data, data.count >= 3
                else { return }
                let kelvin = Double(UInt16(data[data.startIndex + 1]) | UInt16(data[data.startIndex + 2]) << 8)
                let celsius = kelvin - 273.15
                if celsius > 10, celsius < 100 {
                    maxTemp = max(maxTemp, celsius)
                }
            }
            return maxTemp > 0 ? maxTemp : nil
        }

        private static func forEachService(_ className: String, _ body: (io_registry_entry_t) -> Void) {
            var iterator: io_iterator_t = 0
            guard
                IOServiceGetMatchingServices(
                    kIOMainPortDefault, IOServiceMatching(className), &iterator
                ) == KERN_SUCCESS
            else { return }
            defer { IOObjectRelease(iterator) }
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                body(entry)
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
        }
    #endif

    // MARK: HID sensors (Apple Silicon, fallback on Intel)

    private typealias ClientCreate = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias ClientSetMatching = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias ClientCopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias ServiceCopyProperty = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias ServiceCopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias EventGetFloatValue = @convention(c) (AnyObject, Int32) -> Double

    private struct HIDFunctions: @unchecked Sendable {
        let create: ClientCreate
        let setMatching: ClientSetMatching
        let copyServices: ClientCopyServices
        let copyProperty: ServiceCopyProperty
        let copyEvent: ServiceCopyEvent
        let floatValue: EventGetFloatValue

        /// The IOHIDEventSystemClient functions are private: they are looked up
        /// at run time so a missing symbol only hides the HID sensors.
        static let shared: HIDFunctions? = {
            guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else {
                return nil
            }
            func symbol<T>(_ name: String, as _: T.Type) -> T? {
                guard let pointer = dlsym(handle, name) else { return nil }
                return unsafeBitCast(pointer, to: T.self)
            }
            guard
                let create = symbol("IOHIDEventSystemClientCreate", as: ClientCreate.self),
                let setMatching = symbol("IOHIDEventSystemClientSetMatching", as: ClientSetMatching.self),
                let copyServices = symbol("IOHIDEventSystemClientCopyServices", as: ClientCopyServices.self),
                let copyProperty = symbol("IOHIDServiceClientCopyProperty", as: ServiceCopyProperty.self),
                let copyEvent = symbol("IOHIDServiceClientCopyEvent", as: ServiceCopyEvent.self),
                let floatValue = symbol("IOHIDEventGetFloatValue", as: EventGetFloatValue.self)
            else { return nil }
            return HIDFunctions(
                create: create, setMatching: setMatching, copyServices: copyServices,
                copyProperty: copyProperty, copyEvent: copyEvent, floatValue: floatValue
            )
        }()
    }

    private static let kIOHIDEventTypeTemperature: Int64 = 15

    /// Highest value of each kind among the HID temperature sensors
    /// (usage page 0xFF00, usage 5), classified by their product name.
    private static func readHID() -> [TemperatureSensorKind: Double] {
        guard let hid = HIDFunctions.shared,
              let client = hid.create(kCFAllocatorDefault)?.takeRetainedValue()
        else { return [:] }

        let matching = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 0x05] as CFDictionary
        hid.setMatching(client, matching)
        guard let services = hid.copyServices(client)?.takeRetainedValue() as? [AnyObject] else {
            return [:]
        }

        var result: [TemperatureSensorKind: Double] = [:]
        var cpuPerformance: Double = 0  // "tcal" sensors, used only without "tdie1/2"
        for service in services {
            let name = (hid.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String)
                ?? (hid.copyProperty(service, "SensorKey" as CFString)?.takeRetainedValue() as? String)
                ?? ""
            guard let event = hid.copyEvent(service, kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue()
            else { continue }
            let value = hid.floatValue(event, Int32(kIOHIDEventTypeTemperature << 16))
            guard value > 0, value < 150 else { continue }

            let lower = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let kind: TemperatureSensorKind
            if lower.contains("tcal") {
                cpuPerformance = max(cpuPerformance, value)
                continue
            } else if lower.contains("pmu2 tdie") {
                kind = .ram
            } else if lower.contains("tdie1") || lower.contains("tdie2") {
                kind = .cpu
            } else if lower.contains("tdie") || lower.contains("tdev6") || lower.contains("tdev7") {
                kind = .gpu
            } else if lower.contains("nand") || lower.contains("ssd") {
                kind = .ssd
            } else if lower.contains("battery") {
                kind = .battery
            } else {
                kind = .airflow
            }
            result[kind] = max(result[kind] ?? 0, value)
        }
        if (result[.cpu] ?? 0) <= 0, cpuPerformance > 0 {
            result[.cpu] = cpuPerformance
        }
        return result
    }
}

// MARK: - SMC access (Intel)

#if !arch(arm64)
    /// Read-only connection to the AppleSMC user client, using the 80-byte
    /// SMCKeyData_t structure of selector 2 (kSMCHandleYPCEvent).
    private final class SMCConnection {
        private var connection: io_connect_t = 0

        init?() {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
                return nil
            }
        }

        deinit {
            IOServiceClose(connection)
        }

        private static func fourCC(_ string: String) -> UInt32 {
            string.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }

        private func call(_ input: [UInt8]) -> [UInt8]? {
            var input = input
            var output = [UInt8](repeating: 0, count: 80)
            var outputSize = 80
            let result = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &outputSize)
            guard result == KERN_SUCCESS, output[40] == 0 else { return nil }
            return output
        }

        /// Raw bytes, size and type of a key, nil when the SMC does not have it.
        private func read(_ key: String) -> (bytes: [UInt8], size: Int, type: UInt32)? {
            var input = [UInt8](repeating: 0, count: 80)
            withUnsafeBytes(of: Self.fourCC(key)) { input.replaceSubrange(0 ..< 4, with: $0) }
            input[42] = 9  // kSMCGetKeyInfo
            guard let info = call(input) else { return nil }

            let size = info[28 ..< 32].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let type = info[32 ..< 36].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            guard size > 0, size <= 32 else { return nil }

            input[28 ..< 32] = info[28 ..< 32]
            input[42] = 5  // kSMCReadKey
            guard let data = call(input) else { return nil }
            return (Array(data[48 ..< 48 + Int(size)]), Int(size), type)
        }

        private func value(_ key: String) -> Double? {
            guard let (b, size, type) = read(key) else { return nil }
            switch (type, size) {
            case (Self.fourCC("sp78"), 2):
                return Double(Int8(bitPattern: b[0])) + Double(b[1]) / 256
            case (Self.fourCC("sp87"), 2):
                return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 128
            case (Self.fourCC("sp96"), 2):
                return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 64
            case (Self.fourCC("fpe2"), 2):
                return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
            case (Self.fourCC("flt "), 4):
                return Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
            case (_, 1):
                return Double(b[0])
            default:
                return nil
            }
        }

        /// First key whose value falls in the range.
        func firstValid(_ keys: [String], _ range: ClosedRange<Double>) -> Double? {
            for key in keys {
                if let value = value(key), range.contains(value) {
                    return value
                }
            }
            return nil
        }
    }
#endif
