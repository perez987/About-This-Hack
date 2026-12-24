//
//  HCTemperatures.swift
//  About This Hack
//
//  Sensors for the Temperatures tab (real Macs) and the Sensors tab
//  (Hackintoshes), adapted from the thermal reader of the upstream
//  AboutThisMac project (iTGower).
//
//  Real Macs, temperatures only (read()):
//
//  - Intel Macs: AppleSMC keys, with the HID sensors as fallback.
//  - Apple Silicon: the HID temperature sensors (IOHIDEventSystemClient).
//  - Both: one row per NVMe or SATA SSD, read from its SMART data with the
//    IOKit SMART plug-ins (no administrator rights needed). Hard disks are
//    left out: reading their SMART data would wake them up.
//
//  Hackintoshes (readHackintosh()): CPU and GPU temperatures, speed of the
//  main fan and power, from the SMC keys that VirtualSMC and its plug-ins (or
//  FakeSMC) publish, and from the statistics of the graphics driver.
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
    /// Second line of the row: the drive model and BSD name for SSDs.
    var detail: String?
    var isExternal = false
    /// Tells apart several readings of the same kind: the BSD name of each
    /// drive, which also gives their order.
    var key = ""

    var id: String {
        "\(kind.rawValue)-\(key)"
    }

    var systemImage: String {
        kind == .ssd && isExternal ? "externaldrive" : kind.systemImage
    }
}

/// Speed of the main fan (Hackintoshes).
struct FanReading: Equatable, Sendable {
    let rpm: Int
    /// Highest speed, estimated when the board reports none or a bogus one.
    let maxRPM: Int

    init(rpm: Int, reportedMax: Int) {
        self.rpm = rpm
        maxRPM = reportedMax <= rpm || reportedMax < 1500
            ? max(rpm * 3 / 2, 2500) : reportedMax
    }
}

/// Power in watts (Hackintoshes), nil where nothing measures it.
struct PowerReading: Equatable, Sendable {
    var cpu: Double?
    var gpu: Double?
    /// Whole system, only from an SMC key that measures it.
    var system: Double?

    /// The measured system power or, without it, the sum of CPU and GPU.
    var total: Double? {
        if let system { return system }
        guard let cpu, let gpu else { return nil }
        return cpu + gpu
    }

    var isTotalASum: Bool { system == nil }

    /// The SMC reads 0 now and then between updates, which the reader reports
    /// as nil: a row already shown stays. The CPU and the system always use
    /// some power, so they keep their value; an idle GPU can really be at 0.
    func filled(from previous: PowerReading?) -> PowerReading {
        PowerReading(
            cpu: cpu ?? previous?.cpu,
            gpu: gpu ?? previous?.gpu.map { _ in 0 },
            system: system ?? previous?.system
        )
    }
}

/// Everything the tab shows. Fan and power only on Hackintoshes.
struct SensorSnapshot: Equatable, Sendable {
    var temperatures: [TemperatureReading] = []
    var fan: FanReading?
    var power = PowerReading()

    var isEmpty: Bool {
        temperatures.isEmpty && fan == nil && power == PowerReading()
    }

    func celsius(_ kind: TemperatureSensorKind) -> Double? {
        temperatures.first { $0.kind == kind }?.celsius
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
        let drives = DriveTemperatures.read()
        return TemperatureSensorKind.allCases.flatMap { kind -> [TemperatureReading] in
            // One row per drive when their SMART data can be read, otherwise
            // the single SSD sensor of the SMC or HID.
            if kind == .ssd, !drives.isEmpty {
                return drives
            }
            guard let value = values[kind], value > 0.1 else { return [] }
            return [TemperatureReading(kind: kind, celsius: value)]
        }
    }

    // MARK: Hackintoshes

    /// CPU and GPU temperatures, main fan and power of a Hackintosh.
    static func readHackintosh() -> SensorSnapshot {
        var snapshot = SensorSnapshot()
        #if !arch(arm64)
            let smc = SMCConnection()
            let graphics = readGraphicsDriver()

            let cpu = smc?.firstValid(cpuKeys, 10...130)
            // TCGC is the integrated GPU: last, so it never hides a graphics card.
            let gpu = smc?.firstValid(["TG0D", "TG0P", "TG1D"], 10...130)
                ?? graphics?.celsius
                ?? smc?.firstValid(["TCGC"], 10...130)
            if let cpu {
                snapshot.temperatures.append(TemperatureReading(kind: .cpu, celsius: cpu))
            }
            if let gpu {
                snapshot.temperatures.append(TemperatureReading(kind: .gpu, celsius: gpu))
            }

            snapshot.fan = smc?.mainFan()
            // From 0.01: keys that exist but read 0 are skipped.
            snapshot.power = PowerReading(
                cpu: smc?.firstValid(["PCPC", "PC0R", "PC0C", "PCPR"], 0.01...500),
                gpu: graphics?.watts
                    ?? smc?.firstValid(["PCPG", "PG0R", "PG0C", "PCGC"], 0.01...800),
                system: smc?.firstValid(["PSTR", "PDTR", "PT0R"], 0.01...2000)
            )
        #endif
        return snapshot
    }

    #if !arch(arm64)
        private static let cpuKeys = ["TC0P", "TC0D", "TC0E", "TC0F", "TC0C", "TCXC", "TC1C"]

        /// Temperature and power that the driver of a graphics card (AMD) publishes
        /// in the IORegistry; the hottest card when there are several.
        private static func readGraphicsDriver() -> (celsius: Double, watts: Double?)? {
            var result: (celsius: Double, watts: Double?)?
            forEachIOService("IOAccelerator") { entry in
                guard let statistics = IORegistryEntryCreateCFProperty(
                    entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? [String: Any] else { return }
                let celsius = ["Temperature(C)", "GPU Core Temperature", "Die Temperature"]
                    .lazy.compactMap { (statistics[$0] as? NSNumber)?.doubleValue }
                    .first { (10...130).contains($0) }
                guard let celsius, celsius > result?.celsius ?? 0 else { return }
                let watts = (statistics["Total Power(W)"] as? NSNumber)?.doubleValue
                result = (celsius, watts.flatMap { (0.01...800).contains($0) ? $0 : nil })
            }
            return result
        }
    #endif

    // MARK: Intel Macs (SMC)

    #if !arch(arm64)
        private static func readIntel() -> [TemperatureSensorKind: Double] {
            let hid = readHID()
            var result: [TemperatureSensorKind: Double] = [:]

            if let smc = SMCConnection() {
                result[.cpu] = smc.firstValid(cpuKeys, 10...130)
                result[.gpu] = smc.firstValid(["TG0D", "TG0P", "TCGC", "TG1D"], 10...130)
                result[.ssd] = smc.firstValid(["TH0P", "TH0A", "TH0B", "TH0C", "TH1P"], 10...110)
                result[.ram] = smc.firstValid(["TM0P", "TM0S", "TM1P", "TM1S", "Tm0P"], 10...110)
                result[.wifi] = smc.firstValid(["TW0P", "TW0S"], 10...110)
                result[.battery] = smc.firstValid(["TB1T", "TB2T", "TB0T"], 10...80)
                result[.airflow] = smc.firstValid(["TA0P", "TA1P", "Ts0P", "Ts1P"], 10...100)
            }

            for kind in TemperatureSensorKind.allCases where (result[kind] ?? 0) <= 0 {
                result[kind] = hid[kind]
            }
            return result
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

        /// The first fan header in use (one that is turning or has a maximum
        /// speed). The other headers are ignored on purpose.
        func mainFan() -> FanReading? {
            for index in 0 ..< min(Int(value("FNum") ?? 0), 10) {
                let rpm = Int((value("F\(index)Ac") ?? 0).rounded())
                let maximum = Int((value("F\(index)Mx") ?? 0).rounded())
                if rpm > 0 || maximum > 0 {
                    return FanReading(rpm: rpm, reportedMax: maximum)
                }
            }
            return nil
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

// MARK: - IORegistry helper

private func forEachIOService(_ className: String, _ body: (io_registry_entry_t) -> Void) {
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

// MARK: - SSD temperatures (SMART)

/// Temperature of each NVMe and SATA SSD from its SMART data, through the
/// IONVMeSMART and IOATASMART plug-ins of IOKit (the ones smartctl uses).
private enum DriveTemperatures {
    private static var plugInInterfaceID: CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )!
    }
    private static var nvmeUserClientID: CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil, 0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F,
            0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F
        )!
    }
    private static var nvmeInterfaceID: CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil, 0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF,
            0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6
        )!
    }
    private static var ataUserClientID: CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil, 0x24, 0x51, 0x4B, 0x7A, 0x28, 0x04, 0x11, 0xD6,
            0x8A, 0x02, 0x00, 0x30, 0x65, 0x70, 0x48, 0x66
        )!
    }
    private static var ataInterfaceID: CFUUID {
        CFUUIDGetConstantUUIDWithBytes(
            nil, 0x08, 0xAB, 0xE2, 0x1C, 0x20, 0xD4, 0x11, 0xD6,
            0x8D, 0xF6, 0x00, 0x03, 0x93, 0x5A, 0x76, 0xB2
        )!
    }

    // Both interfaces start with IUNKNOWN_C_GUTS (reserved, QueryInterface,
    // AddRef, Release) and two UInt16 (version, revision); SMARTReadData is
    // the first function after them in IONVMeSMARTInterface, and the fifth
    // in IOATASMARTInterface (after SMARTEnableDisableOperations,
    // SMARTEnableDisableAutosave, SMARTReturnStatus and
    // SMARTExecuteOffLineImmediate).
    private typealias ReadData = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> IOReturn
    private typealias Release = @convention(c) (UnsafeMutableRawPointer) -> UInt32
    private static let releaseOffset = 24
    private static let nvmeReadOffset = 40
    private static let ataReadOffset = 72

    static func read() -> [TemperatureReading] {
        var readings: [TemperatureReading] = []
        forEachIOService("IONVMeBlockStorageDevice") { entry in
            guard isSolidState(entry),
                  let bytes = readSMART(entry, client: nvmeUserClientID, interface: nvmeInterfaceID,
                                        readOffset: nvmeReadOffset)
            else { return }
            // NVMe SMART / Health log: composite temperature in kelvin, bytes 1-2.
            let kelvin = Double(UInt16(bytes[1]) | UInt16(bytes[2]) << 8)
            append(kelvin - 273.15, entry, to: &readings)
        }
        forEachIOService("IOAHCIBlockStorageDevice") { entry in
            guard isSolidState(entry),
                  let bytes = readSMART(entry, client: ataUserClientID, interface: ataInterfaceID,
                                        readOffset: ataReadOffset),
                  let celsius = ataTemperature(bytes)
            else { return }
            append(celsius, entry, to: &readings)
        }
        // disk0, disk1… as in Disk Utility, whatever the bus.
        return readings.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    private static func append(_ celsius: Double, _ entry: io_registry_entry_t, to readings: inout [TemperatureReading]) {
        guard celsius > 0, celsius < 120 else { return }
        var entryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(entry, &entryID)
        let bsd = bsdName(entry)
        let parts = [productName(entry), bsd].compactMap { $0 }
        readings.append(TemperatureReading(
            kind: .ssd, celsius: celsius,
            detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
            isExternal: isExternal(entry),
            key: bsd ?? "~\(entryID)"
        ))
    }

    /// SMART attribute 194 (temperature), or 190 (airflow temperature): the
    /// first byte of the raw value. 30 attributes of 12 bytes from offset 2.
    private static func ataTemperature(_ bytes: [UInt8]) -> Double? {
        var airflow: Double?
        for index in 0 ..< 30 {
            let offset = 2 + index * 12
            switch bytes[offset] {
            case 194: return Double(bytes[offset + 5])
            case 190: airflow = Double(bytes[offset + 5])
            default: break
            }
        }
        return airflow
    }

    /// The 512-byte SMART data of a drive, nil when its plug-in is missing.
    private static func readSMART(
        _ service: io_service_t, client: CFUUID, interface: CFUUID, readOffset: Int
    ) -> [UInt8]? {
        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, client, plugInInterfaceID, &plugIn, &score)
            == KERN_SUCCESS, let plugIn, let plugInTable = plugIn.pointee?.pointee
        else { return nil }
        // IODestroyPlugInInterface, not Release: only it closes the drive's
        // SMART user client, which is exclusive (kIOReturnExclusiveAccess
        // on every later read otherwise).
        defer { IODestroyPlugInInterface(plugIn) }

        var smart: LPVOID?
        guard plugInTable.QueryInterface(plugIn, CFUUIDGetUUIDBytes(interface), &smart) == S_OK,
              let smart
        else { return nil }
        let table = smart.load(as: UnsafeRawPointer.self)
        let release = unsafeBitCast(table.load(fromByteOffset: releaseOffset, as: UnsafeRawPointer.self), to: Release.self)
        defer { _ = release(smart) }
        let readData = unsafeBitCast(table.load(fromByteOffset: readOffset, as: UnsafeRawPointer.self), to: ReadData.self)

        var bytes = [UInt8](repeating: 0, count: 512)
        let result = bytes.withUnsafeMutableBytes { readData(smart, $0.baseAddress!) }
        return result == kIOReturnSuccess ? bytes : nil
    }

    private static func characteristics(_ entry: io_registry_entry_t, _ key: String) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
    }

    /// Hard disks are skipped so the tab never spins them up.
    private static func isSolidState(_ entry: io_registry_entry_t) -> Bool {
        let medium = characteristics(entry, "Device Characteristics")?["Medium Type"] as? String
        return medium != "Rotational"
    }

    private static func isExternal(_ entry: io_registry_entry_t) -> Bool {
        let location = characteristics(entry, "Protocol Characteristics")?["Physical Interconnect Location"] as? String
        return location == "External"
    }

    private static func productName(_ entry: io_registry_entry_t) -> String? {
        (characteristics(entry, "Device Characteristics")?["Product Name"] as? String)?
            .trimmingCharacters(in: .whitespaces)
            .nilIfEmpty
    }

    /// BSD name of the whole disk (IOMedia below the device), e.g. "disk2".
    private static func bsdName(_ entry: io_registry_entry_t) -> String? {
        IORegistryEntrySearchCFProperty(
            entry, kIOServicePlane, "BSD Name" as CFString, kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively)
        ) as? String
    }
}
