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
