//
//  HCOpticalDrive.swift
//  About This Hack
//
//  Optical drives (CD, DVD, Blu-ray), internal (SATA / ATAPI) or external
//  (USB, Thunderbolt...), read from the IORegistry. Every MMC drive gets an
//  IOCompactDiscServices, IODVDServices or IOBDServices nub from
//  IOSCSIPeripheralDeviceType05, all subclasses of IOCDBlockStorageDevice,
//  which carries the drive's "Device Characteristics" and "Protocol
//  Characteristics". The disc in the drive, if any, is the IOCDMedia,
//  IODVDMedia or IOBDMedia below it.
//

import Foundation
import IOKit

struct OpticalDrive: Sendable {
    let registryID: UInt64
    let vendor: String
    let product: String
    let firmware: String
    /// "USB", "SATA", "ATAPI"...
    let interconnect: String
    let isInternal: Bool
    /// "Tray" or "Slot".
    let loadingMechanism: String
    let cdFeatures: UInt32
    let dvdFeatures: UInt32
    let bdFeatures: UInt32
    /// BSD name of the inserted disc ("disk4"); nil when the drive is empty.
    let mediaBSDName: String?
    /// Disc type the drive reports: "CD-ROM", "CD-R", "DVD+RW", "BD-ROM"...
    let mediaType: String?

    /// "Optiarc DVD RW AD-7560A".
    var name: String {
        let joined = [vendor, product].filter { !$0.isEmpty }
            .joined(separator: " ")
        return joined.isEmpty ? kindDescription : joined
    }

    /// "DVD Writer", "Blu-ray Reader"...
    var kindDescription: String {
        let format =
            canWrite
            ? NSLocalizedString(
                "storage.optical.writer",
                value: "%@ Writer",
                comment: "Optical drive that writes discs, e.g. DVD Writer"
            )
            : NSLocalizedString(
                "storage.optical.reader",
                value: "%@ Reader",
                comment: "Optical drive that only reads discs, e.g. DVD Reader"
            )
        return String(format: format, family)
    }

    /// Best disc family the drive reads.
    private var family: String {
        if bdFeatures & Self.bdRead != 0 { return "Blu-ray" }
        if dvdFeatures & Self.dvdRead != 0 { return "DVD" }
        return "CD"
    }

    private var canWrite: Bool {
        !cdWrite.isEmpty || !dvdWrite.isEmpty || !bdWrite.isEmpty
    }

    // Feature bits of IOSCSIMultimediaCommandsDevice.h
    private static let cdWriteOnce: UInt32 = 1 << 2
    private static let cdReWriteable: UInt32 = 1 << 3
    private static let dvdRead: UInt32 = 1 << 1
    private static let dvdWriteOnce: UInt32 = 1 << 2
    private static let dvdRandomWriteable: UInt32 = 1 << 3
    private static let dvdReWriteable: UInt32 = 1 << 4
    private static let dvdPlusR: UInt32 = 1 << 7
    private static let dvdPlusRW: UInt32 = 1 << 8
    private static let bdRead: UInt32 = 1 << 0
    private static let bdWrite: UInt32 = 1 << 1

    /// Writable CD formats, as in System Information: "-R, -RW".
    var cdWrite: String {
        var formats: [String] = []
        if cdFeatures & Self.cdWriteOnce != 0 { formats.append("-R") }
        if cdFeatures & Self.cdReWriteable != 0 { formats.append("-RW") }
        return formats.joined(separator: ", ")
    }

    /// Writable DVD formats: "-R, -RAM, -RW, +R, +RW".
    var dvdWrite: String {
        var formats: [String] = []
        if dvdFeatures & Self.dvdWriteOnce != 0 { formats.append("-R") }
        if dvdFeatures & Self.dvdRandomWriteable != 0 { formats.append("-RAM") }
        if dvdFeatures & Self.dvdReWriteable != 0 { formats.append("-RW") }
        if dvdFeatures & Self.dvdPlusR != 0 { formats.append("+R") }
        if dvdFeatures & Self.dvdPlusRW != 0 { formats.append("+RW") }
        return formats.joined(separator: ", ")
    }

    /// Writable Blu-ray formats.
    var bdWrite: String {
        bdFeatures & Self.bdWrite != 0 ? "-R, -RE" : ""
    }

    /// Storage tab icon: the external one has the orange tint.
    var imageName: String {
        isInternal ? "internalOpticalDrive" : "externalOpticalDrive"
    }

    /// Location and interconnect, as the other Storage cards show them:
    /// "External USB".
    var locationDescription: String {
        let location = isInternal ? "Internal" : "External"
        return interconnect.isEmpty ? location : "\(location) \(interconnect)"
    }

    /// Popover rows of the drive (the disc rows come first). The card of a
    /// mounted disc already shows the protocol.
    func details(includingProtocol: Bool = true) -> [DetailItem] {
        var items: [DetailItem] = []
        func add(_ key: String, _ english: String, _ value: String) {
            guard !value.isEmpty else { return }
            items.append(
                DetailItem(
                    key: NSLocalizedString(key, value: english, comment: ""),
                    value: value
                )
            )
        }
        add(
            "storage.key.disc",
            "Disc",
            mediaType
                ?? (mediaBSDName == nil
                    ? NSLocalizedString(
                        "storage.optical.no_disc",
                        value: "No disc",
                        comment: "Empty optical drive"
                    ) : "")
        )
        add("storage.key.bsd_name", "BSD Name", mediaBSDName ?? "")
        add("storage.key.device_model", "Model", product)
        add("gpu.key.vendor", "Vendor", vendor)
        add("storage.key.firmware", "Firmware", firmware)
        add("storage.key.drive_type", "Drive Type", kindDescription)
        add("storage.key.cd_write", "CD-Write", cdWrite)
        add("storage.key.dvd_write", "DVD-Write", dvdWrite)
        add("storage.key.bd_write", "BD-Write", bdWrite)
        let loading =
            switch loadingMechanism.lowercased() {
            case "tray":
                NSLocalizedString("storage.val.tray", value: "Tray", comment: "")
            case "slot":
                NSLocalizedString("storage.val.slot", value: "Slot", comment: "")
            default: loadingMechanism
            }
        add("storage.key.loading", "Loading Mechanism", loading)
        add(
            "storage.key.location",
            "Location",
            isInternal
                ? NSLocalizedString("storage.internal", value: "Internal", comment: "")
                : NSLocalizedString("storage.external", value: "External", comment: "")
        )
        if includingProtocol {
            add("storage.key.protocol", "Protocol", interconnect)
        }
        return items
    }
}

enum OpticalDriveInspector {
    /// Every optical drive attached. Reads the IORegistry only: fast, but
    /// keep it off the main thread like the other Storage tab collectors.
    nonisolated static func drives() -> [OpticalDrive] {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching("IOCDBlockStorageDevice"),
                &iterator
            ) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var drives: [OpticalDrive] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            drives.append(drive(from: service))
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return drives
    }

    private static func drive(from service: io_service_t) -> OpticalDrive {
        let device =
            property(service, "Device Characteristics") as? [String: Any] ?? [:]
        let proto =
            property(service, "Protocol Characteristics") as? [String: Any]
            ?? [:]
        let text = { (key: String) in
            (device[key] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let features = { (key: String) in
            (device[key] as? NSNumber)?.uint32Value ?? 0
        }
        var registryID: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &registryID)
        let media = insertedMedia(below: service)
        let location = proto["Physical Interconnect Location"] as? String ?? ""

        return OpticalDrive(
            registryID: registryID,
            vendor: text("Vendor Name"),
            product: text("Product Name"),
            firmware: text("Product Revision Level"),
            interconnect: proto["Physical Interconnect"] as? String ?? "",
            isInternal: isInternal(
                location: location,
                interconnect: proto["Physical Interconnect"] as? String ?? ""
            ),
            loadingMechanism: text("Loading Mechanism"),
            cdFeatures: features("CD Features"),
            dvdFeatures: features("DVD Features"),
            bdFeatures: features("BD Features"),
            mediaBSDName: media?.bsdName,
            mediaType: media?.type
        )
    }

    /// "Physical Interconnect Location" settles it when present ("Internal" or
    /// "External"). Some drivers leave it out: then a USB, FireWire or
    /// Thunderbolt drive is external and anything else (SATA, ATAPI, SAS...)
    /// internal.
    private static func isInternal(location: String, interconnect: String)
        -> Bool
    {
        switch location.lowercased() {
        case "internal": return true
        case "external": return false
        default:
            let external = ["usb", "firewire", "thunderbolt"]
            return !external.contains { interconnect.lowercased().contains($0) }
        }
    }

    /// The whole-disc IOMedia below the drive's nub, if a disc is inserted.
    private static func insertedMedia(below service: io_service_t) -> (
        bsdName: String, type: String?
    )? {
        var iterator: io_iterator_t = 0
        guard
            IORegistryEntryCreateIterator(
                service,
                kIOServicePlane,
                IOOptionBits(kIORegistryIterateRecursively),
                &iterator
            ) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if IOObjectConformsTo(entry, "IOMedia") != 0,
                property(entry, "Whole") as? Bool == true,
                let bsdName = property(entry, "BSD Name") as? String
            {
                let type = (property(entry, "Type") as? String)
                    .flatMap { $0.isEmpty ? nil : $0 }
                return (bsdName, type)
            }
        }
        return nil
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String)
        -> Any?
    {
        IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
    }
}
