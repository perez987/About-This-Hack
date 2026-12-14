//
//  HCThunderbolt.swift
//  About This Hack
//
//  Tells whether a disk is connected through Thunderbolt (or USB4, which
//  carries PCIe the same way). macOS has no "Thunderbolt" protocol for most of
//  these disks: an NVMe or AHCI controller in a Thunderbolt enclosure is a
//  PCIe device tunnelled through the Thunderbolt link, so DiskArbitration and
//  diskutil report "PCI-Express" (or "SATA"). The tunnel shows in the
//  IORegistry instead, in the IOService plane between the disk's IOMedia and
//  the PCI root. Several signals are checked, from the strongest one:
//
//  1. "Physical Interconnect" = "Thunderbolt" in the Protocol Characteristics
//     (Target Disk Mode and some bridges).
//  2. "IOPCITunnelled" = Yes on a PCI device or bridge: IOPCIFamily sets it on
//     everything behind a Thunderbolt / USB4 tunnel (real Macs, Apple Silicon,
//     and Hackintoshes whose Thunderbolt controller is driven natively).
//  3. "PCI-Thunderbolt" on a bridge: the property Hackintosh SSDTs
//     (SSDT-TbtOnPch and similar) inject on the Thunderbolt bridges.
//  4. An ancestor whose IOKit class name contains "Thunderbolt".
//  5. An Intel Thunderbolt controller bridge (vendor 0x8086 and a known
//     device ID) or Thunderbolt root port of the CPU above the disk: on a
//     Hackintosh with no Thunderbolt driver the enclosure still hangs from the
//     controller's PCIe bridges, which keep their IDs.
//
//  The signal that matched is kept in `evidence`, so a tester can report it.
//

import DiskArbitration
import Foundation
import IOKit
import os

struct ThunderboltConnection: Sendable {
    /// The signal that matched, e.g. "IOPCITunnelled (IOPP)" or
    /// "Intel Thunderbolt bridge 8086:15EA (DSB1)".
    let evidence: String
}

enum ThunderboltDetector {

    /// Thunderbolt connection of the disk behind a mounted volume.
    nonisolated static func connection(ofVolume path: String)
        -> ThunderboltConnection?
    {
        guard let session = DASessionCreate(kCFAllocatorDefault),
            let disk = DADiskCreateFromVolumePath(
                kCFAllocatorDefault,
                session,
                URL(fileURLWithPath: path) as CFURL
            )
        else { return nil }
        return connection(of: disk)
    }

    /// Walks up the IOService plane from the disk's IOMedia. Disk images
    /// (IOHDIX) are never Thunderbolt.
    nonisolated static func connection(of disk: DADisk)
        -> ThunderboltConnection?
    {
        var entry = DADiskCopyIOMedia(disk)
        var found: ThunderboltConnection?
        // Weaker signals found on the way up; a stronger one, further up,
        // wins (several bridges of one tunnel may match).
        var weak: ThunderboltConnection?

        while entry != 0 {
            if IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0
                || IOObjectConformsTo(entry, "IOHDIXController") != 0
            {
                IOObjectRelease(entry)
                return nil
            }

            if let match = strongSignal(entry) {
                found = match
                IOObjectRelease(entry)
                break
            }
            if weak == nil { weak = weakSignal(entry) }

            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(
                entry,
                kIOServicePlane,
                &parent
            )
            IOObjectRelease(entry)
            guard status == KERN_SUCCESS else { break }
            entry = parent
        }

        let result = found ?? weak
        if let result {
            print("Thunderbolt disk detected: \(result.evidence)")
        }
        return result
    }

    // MARK: Signals

    /// Signals 1 to 3: properties that only Thunderbolt / USB4 sets.
    nonisolated private static func strongSignal(_ entry: io_registry_entry_t)
        -> ThunderboltConnection?
    {
        if let proto = property(entry, "Protocol Characteristics")
            as? [String: Any],
            let interconnect = proto["Physical Interconnect"] as? String,
            interconnect.localizedCaseInsensitiveContains("Thunderbolt")
        {
            return ThunderboltConnection(
                evidence: "Physical Interconnect: \(interconnect)"
            )
        }
        if isTrue(property(entry, "IOPCITunnelled")) {
            return ThunderboltConnection(
                evidence: "IOPCITunnelled (\(name(of: entry)))"
            )
        }
        if property(entry, "PCI-Thunderbolt") != nil {
            return ThunderboltConnection(
                evidence: "PCI-Thunderbolt (\(name(of: entry)))"
            )
        }
        return nil
    }

    /// Signals 4 and 5: class names and controller IDs.
    nonisolated private static func weakSignal(_ entry: io_registry_entry_t)
        -> ThunderboltConnection?
    {
        let className = IOObjectCopyClass(entry)?.takeRetainedValue()
            as String? ?? ""
        if className.localizedCaseInsensitiveContains("Thunderbolt") {
            return ThunderboltConnection(evidence: "IOKit class \(className)")
        }
        guard IOObjectConformsTo(entry, "IOPCIDevice") != 0,
            let vendor = pciID(property(entry, "vendor-id")),
            let device = pciID(property(entry, "device-id")),
            vendor == 0x8086,
            thunderboltDeviceIDs.contains(device)
        else { return nil }
        return ThunderboltConnection(
            evidence: String(
                format: "Intel Thunderbolt bridge 8086:%04X (%@)",
                device,
                name(of: entry)
            )
        )
    }

    /// Intel Thunderbolt PCIe bridges (upstream / downstream ports of the
    /// discrete controllers) and the Thunderbolt root ports of the CPUs with
    /// integrated Thunderbolt.
    private static let thunderboltDeviceIDs: Set<Int> = [
        0x1513,  // Light Ridge
        0x151A, 0x151B,  // Eagle Ridge
        0x1547, 0x1549,  // Cactus Ridge
        0x1548,  // Port Ridge
        0x1567, 0x1569,  // Redwood Ridge
        0x156B, 0x156D,  // Falcon Ridge
        0x157E,  // Win Ridge
        0x1576, 0x1578, 0x15C0, 0x15D3, 0x15DA,  // Alpine Ridge
        0x15E7, 0x15EA, 0x15EF,  // Titan Ridge
        0x1133, 0x1136,  // Maple Ridge
        0x0B26,  // Goshen Ridge (Thunderbolt 4 docks and hubs)
        0x8A1D, 0x8A1F, 0x8A21, 0x8A23,  // Ice Lake root ports
        0x9A23, 0x9A25, 0x9A27, 0x9A29,  // Tiger Lake root ports
        0x9A2B, 0x9A2D, 0x9A2F, 0x9A31,
    ]

    // MARK: Helpers

    nonisolated private static func property(
        _ entry: io_registry_entry_t,
        _ key: String
    ) -> Any? {
        IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
    }

    nonisolated private static func isTrue(_ value: Any?) -> Bool {
        switch value {
        case let flag as Bool: flag
        case let number as NSNumber: number.intValue != 0
        case let data as Data: data.contains { $0 != 0 }
        default: false
        }
    }

    /// PCI vendor-id / device-id: 4 bytes, little endian, low 16 bits used.
    nonisolated private static func pciID(_ value: Any?) -> Int? {
        guard let data = value as? Data, data.count >= 2 else { return nil }
        return Int(data[data.startIndex]) | Int(data[data.startIndex + 1]) << 8
    }

    nonisolated private static func name(of entry: io_registry_entry_t)
        -> String
    {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else {
            return "?"
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: - Thunderbolt / USB4 Buses
//
// Every Thunderbolt or USB4 bus of the Mac, with or without devices connected,
// read from system_profiler SPThunderboltDataType. Apple Silicon Macs show one
// "thunderboltusb4_bus_N" per port; Intel Macs show "thunderbolt_bus_N".
// Based on iTGower/AboutThisMac (commit 2431155).

struct ThunderboltDeviceItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let vendor: String?
    let speed: String?
    let firmware: String?
    /// Number of the bus the device (or the first device of its chain) hangs from.
    let busNumber: Int
    /// Upstream device of a daisy-chained device; nil when it is plugged
    /// straight into the bus port.
    let upstreamDevice: String?
}

struct ThunderboltBusItem: Identifiable, Hashable, Sendable {
    let id: String
    let number: Int
    let isUSB4: Bool
    /// Physical port (receptacle) number.
    let port: String?
    let speed: String?
    let vendor: String?
    let firmware: String?
    /// Every device on the bus, daisy-chained ones included.
    let devices: [ThunderboltDeviceItem]

    var kind: String { isUSB4 ? "Thunderbolt / USB4" : "Thunderbolt" }

    var name: String {
        String(
            format: NSLocalizedString("thunderbolt.bus_name", value: "%@ · Bus %d", comment: "Thunderbolt bus card title"),
            kind, number
        )
    }
}

enum ThunderboltBusInspector {

    nonisolated static func buses() -> [ThunderboltBusItem] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPThunderboltDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let items = root["SPThunderboltDataType"] as? [[String: Any]]
        else { return [] }

        // Without Thunderbolt hardware system_profiler does not return an
        // empty list but a single placeholder, {"Thunderbolt": "no_hardware"}:
        // only entries named like a bus ("thunderbolt_bus_N",
        // "thunderboltusb4_bus_N") are buses.
        let busEntries = items.filter {
            (($0["_name"] as? String) ?? "").contains("_bus")
                && !$0.values.contains { ($0 as? String) == "no_hardware" }
        }

        let versions = switchVersions()

        return busEntries.enumerated().map { index, bus in
            let raw = (bus["_name"] as? String) ?? ""
            let version = (bus["switch_uid_key"] as? String).flatMap(parseUID).flatMap { versions[$0] }
            let number = raw.split(separator: "_").last.flatMap { Int($0) } ?? index
            let receptacle = bus["receptacle_1_tag"] as? [String: Any]
            var devices: [ThunderboltDeviceItem] = []
            collectDevices(bus["_items"] as? [[String: Any]], busNumber: number, upstream: nil, into: &devices)
            return ThunderboltBusItem(
                id: "tb-\(raw.isEmpty ? String(index) : raw)",
                number: number,
                isUSB4: raw.contains("usb4"),
                port: receptacle?["receptacle_id_key"] as? String,
                speed: correctedSpeed(
                    (receptacle?["current_speed_key"] as? String) ?? (bus["current_speed_key"] as? String),
                    thunderboltVersion: version
                ),
                vendor: bus["vendor_name_key"] as? String,
                firmware: (bus["switch_version_key"] as? String) ?? (bus["firmware_version_key"] as? String),
                devices: devices
            )
        }
        .sorted { $0.number < $1.number }
    }

    /// "Thunderbolt Version" of every Thunderbolt switch (router) in the
    /// IORegistry, keyed by its UID, the same number system_profiler shows in
    /// hex as "switch_uid_key".
    nonisolated private static func switchVersions() -> [UInt64: Int] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOThunderboltSwitch"), &iterator
        ) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result: [UInt64: Int] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func number(_ key: String) -> NSNumber? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSNumber
            }
            if let uid = number("UID"), let version = number("Thunderbolt Version") {
                result[uid.uint64Value] = version.intValue
            }
        }
        return result
    }

    /// "0x0001000D1A6EE020" → 0x0001000D1A6EE020.
    nonisolated static func parseUID(_ text: String) -> UInt64? {
        var hex = text.trimmingCharacters(in: .whitespaces)
        if hex.lowercased().hasPrefix("0x") { hex.removeFirst(2) }
        return UInt64(hex, radix: 16)
    }

    /// A Thunderbolt 1 port (Light Ridge, Cactus Ridge) has two independent
    /// 10 Gb/s channels: up to Big Sur system_profiler says "Up to 10 Gb/s x2",
    /// later releases add them up as "Up to 20 Gb/s", the speed of Thunderbolt
    /// 2, whose channels are bonded. The Thunderbolt 1 wording is restored.
    nonisolated static func correctedSpeed(_ raw: String?, thunderboltVersion: Int?) -> String? {
        guard let raw, thunderboltVersion == 1 else { return raw }
        let pattern = #"^\s*Up to\s+20\s*Gb/s\s*$"#
        guard raw.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        else { return raw }
        return "Up to 10 Gb/s x2"
    }

    /// Devices hang from the bus and, daisy-chained, from one another.
    nonisolated private static func collectDevices(
        _ list: [[String: Any]]?,
        busNumber: Int,
        upstream upstreamDevice: String?,
        into result: inout [ThunderboltDeviceItem]
    ) {
        for device in list ?? [] {
            let receptacle = device["receptacle_upstream_ambiguous_tag"] as? [String: Any]
            let name = (device["device_name_key"] as? String) ?? (device["_name"] as? String) ?? "Thunderbolt Device"
            result.append(ThunderboltDeviceItem(
                id: "tb-\(busNumber)-\(result.count)",
                name: name,
                vendor: device["vendor_name_key"] as? String,
                speed: (receptacle?["current_speed_key"] as? String) ?? (device["current_speed_key"] as? String),
                firmware: (device["switch_version_key"] as? String) ?? (device["firmware_version_key"] as? String),
                busNumber: busNumber,
                upstreamDevice: upstreamDevice
            ))
            collectDevices(device["_items"] as? [[String: Any]], busNumber: busNumber, upstream: name, into: &result)
        }
    }
}

// MARK: - Localized Speed

extension ThunderboltBusInspector {
    /// system_profiler reports the speed in English only ("Up to 40 Gb/s",
    /// "20 Gb/s", "Up to 10 Gb/s x2" for the two channels of Thunderbolt 1):
    /// the number and the channel count are kept and the rest is translated.
    /// Anything else is shown as is.
    nonisolated static func localizedSpeed(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let pattern = #"^\s*(Up to\s+)?([\d.,]+)\s*Gb/s(?:\s*[x×]\s*(\d+))?\s*$"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
            let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
            let numberRange = Range(match.range(at: 2), in: raw)
        else { return raw }
        let number = String(raw[numberRange])
        let upTo = match.range(at: 1).location != NSNotFound
        let channels = Range(match.range(at: 3), in: raw).map { " x\(raw[$0])" } ?? ""
        return String(
            format: upTo
                ? NSLocalizedString("thunderbolt.speed_up_to", value: "Up to %@ Gb/s", comment: "Thunderbolt maximum speed")
                : NSLocalizedString("thunderbolt.speed_gbps", value: "%@ Gb/s", comment: "Thunderbolt link speed"),
            number
        ) + channels
    }
}

extension ThunderboltBusItem {
    var localizedSpeed: String? { ThunderboltBusInspector.localizedSpeed(speed) }
}

extension ThunderboltDeviceItem {
    var localizedSpeed: String? { ThunderboltBusInspector.localizedSpeed(speed) }
}

// MARK: - Cache for the Thunderbolt tab

/// Last buses read, so the Thunderbolt tab shows them at once when it is
/// opened again while it refreshes them in the background.
/// `system_profiler SPThunderboltDataType` takes a moment: never call
/// `refresh()` on the main thread.
final class ThunderboltStore: Sendable {
    static let shared = ThunderboltStore()

    private let state = OSAllocatedUnfairLock<[ThunderboltBusItem]?>(initialState: nil)

    private init() {}

    /// Buses of the last collection, nil until one has finished.
    func cachedBuses() -> [ThunderboltBusItem]? {
        state.withLock { $0 }
    }

    /// Reads the buses again and caches them.
    func refresh() -> [ThunderboltBusItem] {
        let buses = ThunderboltBusInspector.buses()
        state.withLock { $0 = buses }
        return buses
    }

    /// Collects the buses on a background thread at launch.
    func prewarmInBackground() {
        DispatchQueue.global(qos: .utility).async {
            _ = self.refresh()
        }
    }
}
