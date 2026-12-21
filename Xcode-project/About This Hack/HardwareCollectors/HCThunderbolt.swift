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
    /// Receptacle of the bus the device (or the first device of its chain)
    /// is plugged into.
    let port: String?
    /// Upstream device of a daisy-chained device; nil when it is plugged
    /// straight into the bus port.
    let upstreamDevice: String?
    /// A disk enclosure: a disk behind a Thunderbolt tunnel was matched to it.
    var isStorage = false
    /// PCIe chip of the device ("ASMedia ASM2464PD"), read from the
    /// IORegistry when macOS has no Thunderbolt bus (`PCIeTunnelInspector`).
    var chip: String? = nil

    /// SF Symbol guessed from the name: system_profiler gives no device class.
    /// nil when the name gives nothing away.
    var guessedSymbol: String? {
        let name = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if has("display", "monitor", "studio display", "xdr") { return "display" }
        if has("dock", "hub") { return "cable.connector" }
        if has("audio", "apollo", "interface", "sound") { return "hifispeaker" }
        if has("ssd", "drive", "disk", "raid", "storage", "nvme") { return "externaldrive" }
        if has("gpu", "egpu", "graphics", "razer core", "blackmagic") { return "cpu" }
        if has("ethernet", "network", "10gbe") { return "network" }
        return nil
    }
}

/// Physical port of a bus. A discrete Intel controller (Alpine Ridge, Titan
/// Ridge, Maple Ridge…) has one bus with two receptacles; Apple Silicon has
/// one bus per receptacle.
struct ThunderboltReceptacle: Hashable, Sendable {
    /// Receptacle number ("receptacle_id_key").
    let id: String
    /// Link speed when a device is connected, otherwise the maximum ("Up to 40 Gb/s").
    let speed: String?
    let isConnected: Bool
}

struct ThunderboltBusItem: Identifiable, Hashable, Sendable {
    let id: String
    let number: Int
    let isUSB4: Bool
    /// Physical ports of the bus, by number.
    let receptacles: [ThunderboltReceptacle]
    /// Speed of the bus itself, when system_profiler gives no receptacle.
    let busSpeed: String?
    let vendor: String?
    let firmware: String?
    /// Every device on the bus, daisy-chained ones included.
    let devices: [ThunderboltDeviceItem]
    /// A controller macOS has no Thunderbolt bus for (Hackintosh add-in card
    /// or board controller in firmware-assisted mode): read from its PCIe
    /// bridges by `PCIeTunnelInspector`, without speeds or firmware.
    var isPCIeTunnelOnly = false
    /// "Intel Maple Ridge (JHL8540)", for a controller read from the IORegistry.
    var controllerName: String? = nil
    /// "Thunderbolt 3", "Thunderbolt 4", for a controller read from the IORegistry.
    var generation: String? = nil

    var kind: String { generation ?? (isUSB4 ? "Thunderbolt / USB4" : "Thunderbolt") }

    /// Receptacle numbers, "1" or "1, 2".
    var port: String? {
        receptacles.isEmpty ? nil : receptacles.map(\.id).joined(separator: ", ")
    }

    /// Speed of the connected receptacle, otherwise of the first one.
    var speed: String? {
        (receptacles.first { $0.isConnected } ?? receptacles.first)?.speed ?? busSpeed
    }

    var name: String {
        if let controllerName { return controllerName }
        return String(
            format: NSLocalizedString("thunderbolt.bus_name", value: "%@ · Bus %d", comment: "Thunderbolt bus card title"),
            kind, number
        )
    }
}

enum ThunderboltBusInspector {

    /// The buses macOS reports; when it reports none, the Thunderbolt
    /// controllers found among the PCIe bridges, with what is tunnelled
    /// through them (`PCIeTunnelInspector`).
    nonisolated static func buses() -> [ThunderboltBusItem] {
        #if DEBUG
        if ThunderboltDemo.isEnabled { return ThunderboltDemo.buses(real: profilerBuses()) }
        #endif
        let buses = profilerBuses()
        return buses.isEmpty ? PCIeTunnelInspector.buses() : buses
    }

    nonisolated private static func profilerBuses() -> [ThunderboltBusItem] {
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
        let sockets = switchSockets()

        let buses = busEntries.enumerated().map { index, bus in
            let raw = (bus["_name"] as? String) ?? ""
            let uid = (bus["switch_uid_key"] as? String).flatMap(parseUID)
            let version = uid.flatMap { versions[$0] }
            let number = raw.split(separator: "_").last.flatMap { Int($0) } ?? index
            let ports = receptacles(of: bus, thunderboltVersion: version)
            let hostSockets = uid.flatMap { sockets[$0] } ?? [:]
            var devices: [ThunderboltDeviceItem] = []
            collectDevices(
                bus["_items"] as? [[String: Any]], busNumber: number, upstream: nil, port: nil,
                locate: { portOfDevice(routeString: $0, receptacles: ports, hostSockets: hostSockets) },
                into: &devices
            )
            return ThunderboltBusItem(
                id: "tb-\(raw.isEmpty ? String(index) : raw)",
                number: number,
                isUSB4: raw.contains("usb4"),
                receptacles: ports,
                busSpeed: correctedSpeed(bus["current_speed_key"] as? String, thunderboltVersion: version),
                vendor: bus["vendor_name_key"] as? String,
                firmware: (bus["switch_version_key"] as? String) ?? (bus["firmware_version_key"] as? String),
                devices: devices
            )
        }
        .sorted { $0.number < $1.number }
        return markStorageDevices(buses)
    }

    // MARK: Storage devices

    /// Marks the devices that hold a disk. A device holds one when its name
    /// says so ("SSD", "RAID"…), or when a disk behind a Thunderbolt tunnel
    /// (ThunderboltDetector, as in the Storage tab) names its vendor or its
    /// name in the IORegistry; a Thunderbolt disk left unmatched goes to the
    /// only device whose name gives nothing away, if there is just one.
    nonisolated private static func markStorageDevices(_ buses: [ThunderboltBusItem]) -> [ThunderboltBusItem] {
        guard buses.contains(where: { !$0.devices.isEmpty }) else { return buses }
        let disks = thunderboltDiskDescriptions()
        var storageIDs = Set<String>()
        var unmatchedDisk = false
        let devices = buses.flatMap(\.devices)
        for disk in disks {
            let owners = devices.filter { device in
                guard device.guessedSymbol == nil || device.guessedSymbol == "externaldrive" else { return false }
                return [device.vendor, device.name].compactMap { $0?.lowercased() }
                    .contains { $0.count > 2 && disk.contains($0) }
            }
            if owners.isEmpty { unmatchedDisk = true }
            storageIDs.formUnion(owners.map(\.id))
        }
        for device in devices where device.guessedSymbol == "externaldrive" {
            storageIDs.insert(device.id)
        }
        let unknown = devices.filter { $0.guessedSymbol == nil && !storageIDs.contains($0.id) }
        if unmatchedDisk, unknown.count == 1 { storageIDs.insert(unknown[0].id) }

        return buses.map { bus in
            ThunderboltBusItem(
                id: bus.id, number: bus.number, isUSB4: bus.isUSB4,
                receptacles: bus.receptacles, busSpeed: bus.busSpeed,
                vendor: bus.vendor, firmware: bus.firmware,
                devices: bus.devices.map { device in
                    var device = device
                    device.isStorage = storageIDs.contains(device.id)
                    return device
                }
            )
        }
    }

    /// One lowercase text per whole disk behind a Thunderbolt tunnel: the
    /// names, vendors, products and models of the IORegistry entries from the
    /// disk up to the PCI root.
    nonisolated private static func thunderboltDiskDescriptions() -> [String] {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return [] }
        let matching = IOServiceMatching("IOMedia") as NSMutableDictionary
        matching["IOPropertyMatch"] = ["Whole": true]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [String] = []
        while case let media = IOIteratorNext(iterator), media != 0 {
            defer { IOObjectRelease(media) }
            guard
                let disk = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, media),
                ThunderboltDetector.connection(of: disk) != nil
            else { continue }
            result.append(registryText(from: media))
        }
        return result
    }

    nonisolated private static func registryText(from start: io_registry_entry_t) -> String {
        var parts: [String] = []
        var entry = start
        IOObjectRetain(entry)
        while entry != 0 {
            var buffer = [CChar](repeating: 0, count: 128)
            if IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS {
                parts.append(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let characteristics = property("Device Characteristics") as? [String: Any] {
                parts += ["Vendor Name", "Product Name"].compactMap { characteristics[$0] as? String }
            }
            for key in ["Model", "Vendor Name", "Product Name", "USB Product Name", "USB Vendor Name"] {
                switch property(key) {
                case let text as String: parts.append(text)
                case let data as Data: parts.append(String(decoding: data.prefix { $0 != 0 }, as: UTF8.self))
                default: break
                }
            }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = status == KERN_SUCCESS ? parent : 0
        }
        return parts.joined(separator: " ").lowercased()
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

    /// "receptacle_1_tag", "receptacle_2_tag"… of a bus, by number.
    nonisolated private static func receptacles(of bus: [String: Any], thunderboltVersion: Int?) -> [ThunderboltReceptacle] {
        bus.compactMap { key, value -> (Int, ThunderboltReceptacle)? in
            guard
                key.hasPrefix("receptacle_"), key.hasSuffix("_tag"),
                let order = Int(key.dropFirst("receptacle_".count).dropLast("_tag".count)),
                let info = value as? [String: Any]
            else { return nil }
            return (order, ThunderboltReceptacle(
                id: (info["receptacle_id_key"] as? String) ?? String(order),
                speed: correctedSpeed(info["current_speed_key"] as? String, thunderboltVersion: thunderboltVersion),
                isConnected: (info["receptacle_status_key"] as? String) == "receptacle_connected"
            ))
        }
        .sorted { $0.0 < $1.0 }
        .map(\.1)
    }

    /// "Socket ID" (receptacle) of every lane adapter of every Thunderbolt
    /// switch, keyed by the switch UID and the adapter "Port Number". On a
    /// two-port Intel controller adapters 1–2 are receptacle 1 and 3–4
    /// receptacle 2.
    nonisolated private static func switchSockets() -> [UInt64: [Int: String]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOThunderboltSwitch"), &iterator
        ) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result: [UInt64: [Int: String]] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let uid = IORegistryEntryCreateCFProperty(service, "UID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            else { continue }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            var sockets: [Int: String] = [:]
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard IOObjectConformsTo(child, "IOThunderboltPort") != 0 else { continue }
                func property(_ key: String) -> Any? {
                    IORegistryEntryCreateCFProperty(child, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                guard let number = property("Port Number") as? NSNumber else { continue }
                switch property("Socket ID") {
                case let socket as String: sockets[number.intValue] = socket
                case let socket as NSNumber: sockets[number.intValue] = socket.stringValue
                default: break
                }
            }
            if !sockets.isEmpty { result[uid.uint64Value] = sockets }
        }
        return result
    }

    /// Receptacle a device directly on the bus is plugged into. The lowest
    /// byte of its route string (hex) is the adapter of the host controller
    /// it hangs from: its "Socket ID" gives the receptacle. Without it, a bus
    /// with a single receptacle, or a single one connected, settles it; last,
    /// two lane adapters per receptacle (1–2 → 1, 3–4 → 2).
    nonisolated static func portOfDevice(
        routeString: String?, receptacles: [ThunderboltReceptacle], hostSockets: [Int: String]
    ) -> String? {
        if receptacles.count == 1 { return receptacles[0].id }
        let adapter = routeString
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .map { $0.hasPrefix("0x") ? String($0.dropFirst(2)) : $0 }
            .flatMap { UInt64($0, radix: 16) }
            .map { Int($0 & 0xFF) }
        if let adapter, let socket = hostSockets[adapter] { return socket }
        let connected = receptacles.filter(\.isConnected)
        if connected.count == 1 { return connected[0].id }
        if let adapter, adapter > 0 {
            let id = String((adapter + 1) / 2)
            if receptacles.contains(where: { $0.id == id }) { return id }
        }
        return nil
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
        port upstreamPort: String?,
        locate: (String?) -> String?,
        into result: inout [ThunderboltDeviceItem]
    ) {
        for device in list ?? [] {
            // A daisy-chained device sits on the receptacle of the first device of its chain.
            let port = upstreamDevice == nil ? locate(device["route_string_key"] as? String) : upstreamPort
            let receptacle = device["receptacle_upstream_ambiguous_tag"] as? [String: Any]
            let name = (device["device_name_key"] as? String) ?? (device["_name"] as? String) ?? "Thunderbolt Device"
            result.append(ThunderboltDeviceItem(
                id: "tb-\(busNumber)-\(result.count)",
                name: name,
                vendor: device["vendor_name_key"] as? String,
                speed: (receptacle?["current_speed_key"] as? String) ?? (device["current_speed_key"] as? String),
                firmware: (device["switch_version_key"] as? String) ?? (device["firmware_version_key"] as? String),
                busNumber: busNumber,
                port: port,
                upstreamDevice: upstreamDevice
            ))
            collectDevices(
                device["_items"] as? [[String: Any]], busNumber: busNumber, upstream: name, port: port,
                locate: locate, into: &result
            )
        }
    }
}

// MARK: - Controllers Without a macOS Bus
//
// On a Hackintosh the Thunderbolt controller (an add-in card such as the
// GIGABYTE / MSI / ASUS Alpine, Titan or Maple Ridge cards, or the one on the
// board) often works in firmware-assisted mode: the BIOS sets up the PCIe
// tunnels and macOS sees the enclosures as plain PCIe devices, with no
// Thunderbolt bus (system_profiler: "no_hardware" or "warning_no_family").
// The controller still shows in the IORegistry as its PCIe bridges:
//
//   root port → UPSB (Intel bridge, e.g. 8086:1136)
//                 ├ DSB0 → NHI (Thunderbolt host interface)
//                 ├ DSB1 → port 1: what is tunnelled through it
//                 ├ DSB2 → USB controller (xHCI)
//                 └ DSB3 or DSB4 → port 2
//
// One card per controller, one per connected device (the disks under it give
// its name). Speeds and firmware need the macOS Thunderbolt driver.

/// What hangs from one downstream bridge (DSB) of a controller.
struct PCIeTunnelBranch: Hashable, Sendable {
    /// PCI device number of the downstream bridge: 0 is the NHI, 2 the xHCI.
    let slot: Int
    /// First PCI device behind the bridge, nil when nothing is connected.
    let vendorID: Int?
    let deviceID: Int?
    /// Class and subclass of that device (0x0604 bridge, 0x0880 NHI, 0x0C03 USB).
    let classCode: Int?
    /// "Product Name" of the disks below reached over PCIe (NVMe, AHCI), in
    /// IORegistry order. USB disks on a dock's USB controller do not count.
    let diskNames: [String]
    /// "model" of the PCI endpoints below.
    let models: [String]
}

/// A Thunderbolt controller as its PCIe bridges show it.
struct PCIeTunnelController: Hashable, Sendable {
    /// Device ID of the upstream bridge (UPSB).
    let deviceID: Int
    let branches: [PCIeTunnelBranch]
}

enum PCIeTunnelInspector {

    /// Intel Thunderbolt controllers by the device ID of their upstream
    /// bridge (the downstream bridges carry the same ID).
    nonisolated static let controllers: [Int: (name: String, generation: String)] = [
        0x1513: ("Intel Light Ridge", "Thunderbolt"),
        0x1547: ("Intel Cactus Ridge (DSL3510)", "Thunderbolt"),
        0x1549: ("Intel Cactus Ridge (DSL3310)", "Thunderbolt"),
        0x1567: ("Intel Redwood Ridge (DSL4510)", "Thunderbolt 2"),
        0x1569: ("Intel Redwood Ridge (DSL4410)", "Thunderbolt 2"),
        0x156B: ("Intel Falcon Ridge (DSL5320)", "Thunderbolt 2"),
        0x156D: ("Intel Falcon Ridge (DSL5520)", "Thunderbolt 2"),
        0x1576: ("Intel Alpine Ridge (DSL6340)", "Thunderbolt 3"),
        0x1578: ("Intel Alpine Ridge (DSL6540)", "Thunderbolt 3"),
        0x15C0: ("Intel Alpine Ridge LP (JHL6240)", "Thunderbolt 3"),
        0x15D3: ("Intel Alpine Ridge (JHL6540)", "Thunderbolt 3"),
        0x15DA: ("Intel Alpine Ridge (JHL6340)", "Thunderbolt 3"),
        0x15E7: ("Intel Titan Ridge (JHL7340)", "Thunderbolt 3"),
        0x15EA: ("Intel Titan Ridge (JHL7540)", "Thunderbolt 3"),
        0x15EF: ("Intel Titan Ridge (JHL7440)", "Thunderbolt 3"),
        0x1133: ("Intel Maple Ridge (JHL8340)", "Thunderbolt 4"),
        0x1136: ("Intel Maple Ridge (JHL8540)", "Thunderbolt 4"),
    ]

    /// PCIe chips of enclosures and docks, by vendor and device ID.
    nonisolated static let chips: [Int: String] = [
        0x1B21_2463: "ASMedia ASM2464PD",
        0x1B21_2464: "ASMedia ASM2464PD",
        0x8086_0B26: "Intel Goshen Ridge (JHL8440)",
    ]

    nonisolated static let vendors: [Int: String] = [
        0x1002: "AMD", 0x1022: "AMD", 0x10DE: "NVIDIA", 0x1344: "Micron", 0x144D: "Samsung",
        0x14E4: "Broadcom", 0x15B7: "Western Digital", 0x1912: "Renesas", 0x197B: "JMicron",
        0x1987: "Phison", 0x1B21: "ASMedia", 0x1C5C: "SK hynix", 0x1D6A: "Aquantia",
        0x126F: "Silicon Motion", 0x8086: "Intel",
    ]

    nonisolated static func buses() -> [ThunderboltBusItem] {
        readControllers().enumerated().map { bus(from: $1, number: $0) }
    }

    /// The card data of a controller: its ports are the downstream bridges
    /// other than the NHI and the USB controller, numbered in slot order.
    nonisolated static func bus(from controller: PCIeTunnelController, number: Int) -> ThunderboltBusItem {
        let known = controllers[controller.deviceID]
        let controllerName = known?.name ?? String(format: "Intel Thunderbolt (8086:%04X)", controller.deviceID)
        let ports = controller.branches
            .filter { branch in
                if let classCode = branch.classCode { return classCode != 0x0880 && classCode != 0x0C03 }
                return branch.slot != 0 && branch.slot != 2
            }
            .sorted { $0.slot < $1.slot }

        var devices: [ThunderboltDeviceItem] = []
        let receptacles = ports.enumerated().map { index, branch in
            let port = String(index + 1)
            if let vendorID = branch.vendorID, let deviceID = branch.deviceID {
                let chip = chips[vendorID << 16 | deviceID]
                    ?? controllers[deviceID].flatMap { vendorID == 0x8086 ? $0.name : nil }
                    ?? String(format: "%@ %04X:%04X", vendors[vendorID] ?? "PCI", vendorID, deviceID)
                let name = branch.diskNames.isEmpty
                    ? (branch.models.first ?? chip)
                    : branch.diskNames.joined(separator: ", ")
                devices.append(ThunderboltDeviceItem(
                    id: "tb-pcie-\(number)-\(port)",
                    name: name,
                    vendor: vendors[vendorID],
                    speed: nil,
                    firmware: nil,
                    busNumber: number,
                    port: port,
                    upstreamDevice: nil,
                    isStorage: !branch.diskNames.isEmpty,
                    chip: chip
                ))
            }
            return ThunderboltReceptacle(id: port, speed: nil, isConnected: branch.vendorID != nil)
        }
        return ThunderboltBusItem(
            id: "tb-pcie-\(number)",
            number: number,
            isUSB4: false,
            receptacles: receptacles,
            busSpeed: nil,
            vendor: "Intel",
            firmware: nil,
            devices: devices,
            isPCIeTunnelOnly: true,
            controllerName: controllerName,
            generation: known?.generation
        )
    }

    // MARK: IORegistry

    /// Every upstream bridge of a known Intel Thunderbolt controller that is
    /// not itself tunnelled and does not hang from another one (its
    /// downstream bridges share its device ID).
    nonisolated private static func readControllers() -> [PCIeTunnelController] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &iterator
        ) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [PCIeTunnelController] = []
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            guard
                pciID(device, "vendor-id") == 0x8086,
                let deviceID = pciID(device, "device-id"),
                controllers[deviceID] != nil,
                classCode(device) == 0x0604,
                property(device, "IOPCITunnelled") == nil,
                !parentIsThunderboltBridge(device)
            else { continue }
            var branches: [PCIeTunnelBranch] = []
            forEachPCIChild(of: device) { bridge in
                branches.append(branch(bridge))
            }
            result.append(PCIeTunnelController(deviceID: deviceID, branches: branches))
        }
        return result
    }

    nonisolated private static func branch(_ bridge: io_registry_entry_t) -> PCIeTunnelBranch {
        var first: (vendor: Int?, device: Int?, classCode: Int?)?
        forEachPCIChild(of: bridge) { child in
            if first == nil {
                first = (pciID(child, "vendor-id"), pciID(child, "device-id"), classCode(child))
            }
        }
        var disks: [String] = []
        var models: [String] = []
        var iterator: io_iterator_t = 0
        if IORegistryEntryCreateIterator(
            bridge, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator
        ) == KERN_SUCCESS {
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                if IOObjectConformsTo(entry, "IOBlockStorageDevice") != 0 {
                    // A dock is named after its enclosure disks, not after a
                    // USB stick plugged into its USB ports.
                    let interconnect = (property(entry, "Protocol Characteristics") as? [String: Any])?["Physical Interconnect"] as? String
                    guard isPCIeDisk(interconnect: interconnect), !hangsFromUSB(entry),
                          let characteristics = property(entry, "Device Characteristics") as? [String: Any],
                          let name = (characteristics["Product Name"] as? String)?.trimmingCharacters(in: .whitespaces),
                          !name.isEmpty
                    else { continue }
                    disks.append(name)
                } else if IOObjectConformsTo(entry, "IOPCIDevice") != 0, classCode(entry) != 0x0604,
                          let model = text(property(entry, "model")), !model.isEmpty {
                    models.append(model)
                }
            }
            IOObjectRelease(iterator)
        }
        return PCIeTunnelBranch(
            slot: slot(of: bridge),
            vendorID: first?.vendor,
            deviceID: first?.device,
            classCode: first?.classCode,
            diskNames: disks,
            models: models
        )
    }

    /// Whether a disk counts for naming a tunnelled device: everything but
    /// USB ("USB", also for UAS), so NVMe ("PCI-Express") and AHCI ("SATA")
    /// disks of an enclosure do, a USB stick on a dock does not.
    nonisolated static func isPCIeDisk(interconnect: String?) -> Bool {
        guard let interconnect else { return true }
        return !interconnect.localizedCaseInsensitiveContains("USB")
    }

    /// Whether a USB device sits above `entry` in the IOService plane.
    nonisolated private static func hangsFromUSB(_ entry: io_registry_entry_t) -> Bool {
        var current = entry
        IOObjectRetain(current)
        while current != 0 {
            if IOObjectConformsTo(current, "IOUSBHostDevice") != 0 || IOObjectConformsTo(current, "IOUSBDevice") != 0 {
                IOObjectRelease(current)
                return true
            }
            if IOObjectConformsTo(current, "IOPCIDevice") != 0 {
                IOObjectRelease(current)
                return false
            }
            var parent: io_registry_entry_t = 0
            let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            current = status == KERN_SUCCESS ? parent : 0
        }
        return false
    }

    /// Calls `body` with every PCI device one bridge below `device`
    /// (IOPCIDevice → IOPCI2PCIBridge → IOPCIDevice in the IOService plane).
    nonisolated private static func forEachPCIChild(
        of device: io_registry_entry_t, _ body: (io_registry_entry_t) -> Void
    ) {
        forEachChild(of: device) { bridge in
            guard IOObjectConformsTo(bridge, "IOPCI2PCIBridge") != 0 else { return }
            forEachChild(of: bridge) { child in
                if IOObjectConformsTo(child, "IOPCIDevice") != 0 { body(child) }
            }
        }
    }

    nonisolated private static func forEachChild(
        of entry: io_registry_entry_t, _ body: (io_registry_entry_t) -> Void
    ) {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            body(child)
            IOObjectRelease(child)
        }
    }

    /// Whether the PCI device above `device` (through its IOPCI2PCIBridge)
    /// is a Thunderbolt bridge: then `device` is a downstream bridge.
    nonisolated private static func parentIsThunderboltBridge(_ device: io_registry_entry_t) -> Bool {
        var bridge: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(device, kIOServicePlane, &bridge) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(bridge) }
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(bridge, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(parent) }
        guard IOObjectConformsTo(parent, "IOPCIDevice") != 0 else { return false }
        return pciID(parent, "vendor-id") == 0x8086 && pciID(parent, "device-id").map { controllers[$0] != nil } == true
    }

    /// PCI device number from the location in the IOService plane ("3" or "1c,4").
    nonisolated private static func slot(of device: io_registry_entry_t) -> Int {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetLocationInPlane(device, kIOServicePlane, &buffer) == KERN_SUCCESS else { return -1 }
        let location = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return location.split(separator: ",").first.flatMap { Int($0, radix: 16) } ?? -1
    }

    nonisolated private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// vendor-id / device-id: 4 bytes, little endian, low 16 bits used.
    nonisolated private static func pciID(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        guard let data = property(entry, key) as? Data, data.count >= 2 else { return nil }
        return Int(data[data.startIndex]) | Int(data[data.startIndex + 1]) << 8
    }

    /// class-code <00040600> (0x00060400) → 0x0604.
    nonisolated private static func classCode(_ entry: io_registry_entry_t) -> Int? {
        guard let data = property(entry, "class-code") as? Data, data.count >= 3 else { return nil }
        return Int(data[data.startIndex + 1]) | Int(data[data.startIndex + 2]) << 8
    }

    nonisolated private static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String: string.trimmingCharacters(in: .whitespaces)
        case let data as Data: String(decoding: data.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        default: nil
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

extension ThunderboltReceptacle {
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

// MARK: - Demo data (README screenshots)

#if DEBUG
/// Fake Thunderbolt hardware for screenshots. Debug builds launched with
/// `-ATHDemoThunderbolt YES` only.
enum ThunderboltDemo {
    nonisolated static let diskModel = "Samsung SSD 980 PRO 2TB"

    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "ATHDemoThunderbolt")
    }

    /// The Mac's real buses, the first one with a Thunderbolt disk plugged
    /// into its port and an eGPU daisy-chained behind it. Without a real bus,
    /// an Alpine Ridge controller with the eGPU in port 1 and the disk in port 2.
    nonisolated static func buses(real: [ThunderboltBusItem]) -> [ThunderboltBusItem] {
        guard let first = real.first else { return alpineRidge() }
        let port = first.receptacles.first?.id
        let receptacles = first.receptacles.enumerated().map { index, receptacle in
            ThunderboltReceptacle(id: receptacle.id, speed: receptacle.speed, isConnected: index == 0)
        }
        let speed = first.receptacles.first?.speed ?? first.busSpeed ?? "Up to 40 Gb/s"
        let enclosure = "Envoy Ultra"
        var disk = ThunderboltDeviceItem(
            id: "tb-demo-disk", name: enclosure, vendor: "OWC", speed: speed,
            firmware: "56.2", busNumber: first.number, port: port, upstreamDevice: nil
        )
        disk.isStorage = true
        let eGPU = ThunderboltDeviceItem(
            id: "tb-demo-egpu", name: "AMD Radeon RX 6600 XT eGPU", vendor: "Sonnet Technologies",
            speed: speed, firmware: "31.1", busNumber: first.number, port: port, upstreamDevice: enclosure
        )
        let demoBus = ThunderboltBusItem(
            id: first.id, number: first.number, isUSB4: first.isUSB4,
            receptacles: receptacles, busSpeed: first.busSpeed,
            vendor: first.vendor, firmware: first.firmware,
            devices: first.devices + [disk, eGPU]
        )
        return [demoBus] + real.dropFirst()
    }

    /// Alpine Ridge controller with an eGPU in port 1 and a disk in port 2.
    nonisolated private static func alpineRidge() -> [ThunderboltBusItem] {
        let controller = PCIeTunnelController(deviceID: 0x15D3, branches: [
            PCIeTunnelBranch(
                slot: 1, vendorID: 0x8086, deviceID: 0x1576, classCode: 0x0604,
                diskNames: [], models: ["AMD Radeon RX 6600 XT"]
            ),
            PCIeTunnelBranch(
                slot: 4, vendorID: 0x8086, deviceID: 0x15EF, classCode: 0x0604,
                diskNames: [diskModel], models: []
            ),
        ])
        return [PCIeTunnelInspector.bus(from: controller, number: 0)]
    }
}
#endif
