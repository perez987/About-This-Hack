//
//  ViewControllerStorage.swift
//  About This Hack
//
//  SwiftUI Storage tab: one card per mounted local volume (startup disk first)
//  with disk icon, capacity info and usage progress bar. Two or more volumes
//  are shown one at a time in a carousel (PagedCarousel.swift).
//

import AppKit
import DiskArbitration
import IOKit
import SwiftUI

// MARK: - Storage View

struct StorageView: View {
    @State private var volumes: [StorageVolume] = [
        StorageViewModel.startupVolume()
    ]
    /// Popover hardware details already read, by mount point; cleared each
    /// time the tab appears.
    @State private var detailsCache: [String: [DetailItem]] = [:]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            PagedCarousel(items: volumes, pageWidth: 320) { volume in
                StorageCard(
                    volume: volume,
                    cachedDetails: $detailsCache[volume.id]
                )
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            detailsCache.removeAll()
            await reload()
        }
        // Follow volumes being mounted, ejected or renamed while the tab is open.
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.didMountNotification
            )
        ) { _ in
            Task { await reload() }
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.didUnmountNotification
            )
        ) { _ in
            Task { await reload() }
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(
                for: NSWorkspace.didRenameVolumeNotification
            )
        ) { _ in
            Task { await reload() }
        }
    }

    private func reload() async {
        let others = await StorageViewModel.otherVolumes()
        let updated = [volumes[0]] + others
        if updated.map(\.id) != volumes.map(\.id) {
            volumes = updated
        }
    }
}

// MARK: - Model

struct StorageVolume: Identifiable, Sendable {
    /// Mount point ("/" for the startup disk).
    let id: String
    /// Volume name, shown in the popover header.
    let name: String
    let imageName: String
    /// Two lines: "Name (Location Protocol)" and size / available space.
    let summary: String
    let usedFraction: Double
    /// Shows the eject button: external disks, removable media and disk
    /// images (never the startup disk).
    var isEjectable = false
    /// Mount point, file system and protocol, shown in the popover while
    /// the hardware details load.
    let baseDetails: [DetailItem]
    /// Shows the usage bar (not for an optical drive without a mounted disc).
    var showsUsage = true
    /// Whole disk ejected by the eject button when the card has no mount
    /// point (a disc that macOS did not mount: blank, unreadable...).
    var ejectBSDName: String?
    /// Hardware details known in advance (optical drives): the popover shows
    /// them instead of inspecting the disk, and has no EFI section.
    var hardwareDetails: [DetailItem]?

    /// Image of a Thunderbolt bus card (asset logoThunderbolt).
    static let thunderboltBusImageName = "logoThunderbolt"

    /// Side of the card icon: a Thunderbolt bus logo is no larger than the
    /// Network and Bluetooth tab icons (84 pt), disks keep 120 pt.
    var iconSize: CGFloat {
        imageName == Self.thunderboltBusImageName ? 100 : 120
    }

    /// The generic disk icon stands in for a missing OS-specific one.
    var image: NSImage {
        // SF Symbol cards (Thunderbolt buses): "symbol:bolt.horizontal"
        if imageName.hasPrefix("symbol:") {
            let symbol = NSImage(
                systemSymbolName: String(imageName.dropFirst("symbol:".count)),
                accessibilityDescription: nil
            )
            return symbol?.withSymbolConfiguration(
                .init(pointSize: 96, weight: .light)
            ) ?? NSImage()
        }
        let location = imageName.hasSuffix("External") ? "external" : "internal"
        return NSImage(named: imageName)
            ?? NSImage(named: location + "Disk")
            ?? NSImage()
    }
}

// MARK: - View Model

enum StorageViewModel {
    /// Disk icon name, e.g. "Sequoia External". The icon depends only on
    /// how the disk is connected, whatever its medium (SSD, HDD, flash):
    /// internal disks get the hard disk drawing, external ones the solid
    /// state drawing. `osName` is the system installed on the volume: a macOS
    /// release, "Windows" or "Linux". When it holds none (nil) or an unknown
    /// macOS release (""), the generic icon is used: "internalDisk" or
    /// "externalDisk".
    private static func imageName(external: Bool, osName: String?) -> String {
        guard let osName, !osName.isEmpty else {
            return external ? "externalDisk" : "internalDisk"
        }
        return "\(osName) \(external ? "External" : "Internal")"
    }

    /// The startup disk, from the data already collected at launch.
    static func startupVolume() -> StorageVolume {
        let hc = HardwareCollector.shared
        let thunderbolt = startupThunderbolt
        let osSpecific =
            thunderbolt != nil
            ? thunderboltImageName
            : imageName(
                external: hc.deviceLocation == "External",
                osName: HCVersion.shared.osName
            )
        let summary =
            thunderbolt != nil
            ? hc.storageData.replacingOccurrences(
                of: "(\(hc.deviceLocation) \(hc.deviceProtocol))",
                with: "(External Thunderbolt)"
            )
            : hc.storageData
        let root = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeNameKey, .volumeLocalizedFormatDescriptionKey,
        ])
        return StorageVolume(
            id: "/",
            name: root?.volumeName ?? HCStartupDisk.shared.getStartupDisk(),
            imageName: osSpecific,
            summary: summary,
            usedFraction: hc.storagePercent,
            baseDetails: baseDetails(
                mountPoint: "/",
                fileSystem: root?.volumeLocalizedFormatDescription,
                protocol: thunderbolt != nil
                    ? thunderboltProtocol(over: hc.deviceProtocol)
                    : hc.deviceProtocol,
                system: runningSystemDescription()
            )
        )
    }

    private static func baseDetails(
        mountPoint: String,
        fileSystem: String?,
        protocol proto: String,
        system: String? = nil
    ) -> [DetailItem] {
        var items = [
            DetailItem(
                key: NSLocalizedString(
                    "storage.key.mount_point",
                    value: "Mount Point",
                    comment: ""
                ),
                value: mountPoint
            )
        ]
        if let fileSystem, !fileSystem.isEmpty {
            items.append(
                DetailItem(
                    key: NSLocalizedString(
                        "storage.key.filesystem",
                        value: "File System",
                        comment: ""
                    ),
                    value: fileSystem
                )
            )
        }
        if !proto.isEmpty {
            items.append(
                DetailItem(
                    key: NSLocalizedString(
                        "storage.key.protocol",
                        value: "Protocol",
                        comment: ""
                    ),
                    value: proto
                )
            )
        }
        if let system, !system.isEmpty {
            items.append(
                DetailItem(
                    key: NSLocalizedString(
                        "storage.key.system",
                        value: "Operating System",
                        comment: ""
                    ),
                    value: system
                )
            )
        }
        return items
    }

    /// "macOS Sequoia 15.4 (24E248)" for the startup disk.
    private static func runningSystemDescription() -> String {
        let version = HCVersion.shared
        guard !version.osNumber.isEmpty else { return "" }
        let name = version.osName.isEmpty ? "" : " \(version.osName)"
        let build =
            version.osBuildNumber.isEmpty ? "" : " (\(version.osBuildNumber))"
        return "macOS\(name) \(version.osNumber)\(build)"
    }

    /// Every other local volume mounted under /Volumes (external disks,
    /// other internal partitions, disk images), internal ones first.
    static func otherVolumes() async -> [StorageVolume] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: collectOtherVolumes())
            }
        }
    }

    private static func collectOtherVolumes() -> [StorageVolume] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeLocalizedFormatDescriptionKey,
            .volumeIsLocalKey,
        ]
        guard
            let urls = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: keys,
                options: [.skipHiddenVolumes]
            ),
            let session = DASessionCreate(kCFAllocatorDefault)
        else { return [] }

        // Order of the cards: internal volumes, external disks, optical
        // drives, disk images.
        var found: [(volume: StorageVolume, rank: Int)] = []
        let opticalDrives = OpticalDriveInspector.drives()
        var mountedDiscs = Set<String>()
        let installedByGroup = installedSystemByVolumeGroup(
            urls: urls,
            session: session
        )

        for url in urls {
            let path = url.path
            guard path.hasPrefix("/Volumes/"), !isSystemVolume(path),
                let values = try? url.resourceValues(forKeys: Set(keys)),
                values.volumeIsLocal ?? false,
                let name = values.volumeName, !name.isEmpty,
                let total = values.volumeTotalCapacity, total > 0,
                let free = values.volumeAvailableCapacity
            else { continue }

            // APFS helper volumes that macOS sometimes mounts under /Volumes.
            let lowerName = name.lowercased()
            if ["recovery", "update", "preboot", " vm"].contains(where: {
                lowerName.contains($0)
            }) {
                continue
            }

            guard
                let disk = DADiskCreateFromVolumePath(
                    kCFAllocatorDefault,
                    session,
                    url as CFURL
                ),
                let description = DADiskCopyDescription(disk)
                    as? [String: Any]
            else { continue }

            let isDiskImage =
                isDiskImageMedia(disk) || rawProtocol(description) == "Disk Image"
                || rawProtocol(description) == "Virtual Interface"
            let thunderbolt =
                isDiskImage ? nil : ThunderboltDetector.connection(of: disk)
            // A Thunderbolt disk is always external, even when a tunnelled
            // NVMe controller claims to be internal (Hackintoshes).
            let isInternal =
                thunderbolt == nil
                && description[kDADiskDescriptionDeviceInternalKey as String]
                    as? Bool ?? false
            let rawProtocol = rawProtocol(description)
            let wholeDisk = DADiskCopyWholeDisk(disk)
                .flatMap { DADiskGetBSDName($0) }
                .map { String(cString: $0) }
            if let wholeDisk,
                let drive = opticalDrives.first(where: {
                    $0.mediaBSDName == wholeDisk
                })
            {
                mountedDiscs.insert(wholeDisk)
                found.append(
                    (
                        mountedDisc(
                            path: path,
                            name: name,
                            values: values,
                            total: total,
                            free: free,
                            drive: drive
                        ), 2
                    )
                )
                continue
            }
            let isEjectable =
                !isInternal || isDiskImage
                || description[kDADiskDescriptionMediaEjectableKey as String]
                    as? Bool ?? false
                || description[kDADiskDescriptionMediaRemovableKey as String]
                    as? Bool ?? false

            // Same wording as diskutil, which the startup disk line uses.
            let location = isInternal ? "Internal" : "External"
            let proto =
                isDiskImage
                ? "Disk Image"
                : rawProtocol.replacingOccurrences(
                    of: " fabric$",
                    with: "",
                    options: [.regularExpression, .caseInsensitive]
                )
            // The card says "Thunderbolt"; the popover keeps the protocol
            // macOS reports for the tunnelled controller.
            let shownProtocol = thunderbolt != nil ? "Thunderbolt" : proto
            let freeFraction = Double(free) / Double(total)
            let summary = summary(
                name: name,
                location: shownProtocol.isEmpty
                    ? location : "\(location) \(shownProtocol)",
                total: total,
                free: free
            )

            let system =
                installedSystem(atVolume: path)
                ?? volumeGroupUUID(of: disk).flatMap { installedByGroup[$0] }
                ?? installedLinux(atVolume: path, description: description)
            let volume = StorageVolume(
                id: path,
                name: name,
                imageName: thunderbolt != nil
                    ? thunderboltImageName
                    : imageName(
                        external: !isInternal || isDiskImage,
                        osName: system?.iconName
                    ),
                summary: summary,
                usedFraction: 1 - freeFraction,
                isEjectable: isEjectable,
                baseDetails: baseDetails(
                    mountPoint: path,
                    fileSystem: fileSystemDescription(
                        values.volumeLocalizedFormatDescription
                    ),
                    protocol: thunderbolt != nil
                        ? thunderboltProtocol(over: proto) : proto,
                    system: system?.description
                )
            )
            found.append((volume, isDiskImage ? 3 : (isInternal ? 0 : 1)))
        }

        // Drives with no mounted disc get a card of their own.
        for drive in opticalDrives {
            if let disc = drive.mediaBSDName, mountedDiscs.contains(disc) {
                continue
            }
            found.append((emptyOpticalDrive(drive), 2))
        }

        // Thunderbolt / USB4 buses, with or without devices, after the
        // optical drives
        for bus in ThunderboltBusInspector.buses() {
            found.append((thunderboltBus(bus), 2))
        }

        return found.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.volume.id.localizedStandardCompare($1.volume.id)
                == .orderedAscending
        }.map(\.volume)
    }

    /// Two summary lines, as the startup disk shows them: "Name (Location
    /// Protocol)" and size / available space.
    private static func summary(
        name: String,
        location: String,
        total: Int,
        free: Int
    ) -> String {
        let sizeGB = Double(total) / 1_000_000_000
        let freeGB = Double(free) / 1_000_000_000
        let freeFraction = Double(free) / Double(total)
        let available = NSLocalizedString(
            "storage.available",
            comment: "Available storage label"
        )
        return """
            \(name) (\(location))
            \(String(format: "%.2f", sizeGB)) GB (\(String(format: "%.2f", freeGB)) GB \(available) - \(String(format: "%.2f", freeFraction * 100))%)
            """
    }

    // MARK: Thunderbolt

    /// Orange Thunderbolt enclosure, for every disk on Thunderbolt (they are
    /// all external; the OS installed on it is shown in the popover).
    private static let thunderboltImageName = "externalThunderbolt"

    /// Booting from a Thunderbolt disk (read once: IOKit only, no shell).
    private static let startupThunderbolt =
        ThunderboltDetector.connection(ofVolume: "/")

    /// "Thunderbolt (PCI-Express)": the protocol macOS reports is the one of
    /// the controller in the enclosure.
    private static func thunderboltProtocol(over proto: String) -> String {
        proto.isEmpty || proto.localizedCaseInsensitiveContains("Thunderbolt")
            ? "Thunderbolt" : "Thunderbolt (\(proto))"
    }

    private static func rawProtocol(_ description: [String: Any]) -> String {
        description[kDADiskDescriptionDeviceProtocolKey as String]
            as? String ?? ""
    }

    // MARK: Optical drives

    /// Mounted disc in an optical drive (CD, DVD, Blu-ray, audio CD).
    private static func mountedDisc(
        path: String,
        name: String,
        values: URLResourceValues,
        total: Int,
        free: Int,
        drive: OpticalDrive
    ) -> StorageVolume {
        StorageVolume(
            id: path,
            name: name,
            imageName: drive.imageName,
            summary: summary(
                name: name,
                location: drive.locationDescription,
                total: total,
                free: free
            ),
            usedFraction: 1 - Double(free) / Double(total),
            isEjectable: true,
            baseDetails: baseDetails(
                mountPoint: path,
                fileSystem: values.volumeLocalizedFormatDescription,
                protocol: drive.interconnect
            ),
            hardwareDetails: drive.details(includingProtocol: false)
        )
    }

    /// Optical drive that is empty or holds a disc macOS did not mount
    /// (blank, unreadable...).
    private static func emptyOpticalDrive(_ drive: OpticalDrive) -> StorageVolume {
        let disc =
            drive.mediaType
            ?? (drive.mediaBSDName == nil
                ? NSLocalizedString(
                    "storage.optical.no_disc",
                    value: "No disc",
                    comment: "Empty optical drive"
                )
                : NSLocalizedString(
                    "storage.optical.disc_inserted",
                    value: "Disc inserted",
                    comment: "Optical drive holding a disc that is not mounted"
                ))
        return StorageVolume(
            id: "optical:\(drive.registryID):\(drive.mediaBSDName ?? "")",
            name: drive.name,
            imageName: drive.imageName,
            summary: """
                \(drive.name) (\(drive.locationDescription))
                \(drive.kindDescription) · \(disc)
                """,
            usedFraction: 0,
            isEjectable: drive.mediaBSDName != nil,
            baseDetails: [],
            showsUsage: false,
            ejectBSDName: drive.mediaBSDName,
            hardwareDetails: drive.details()
        )
    }

    /// Card of a Thunderbolt / USB4 bus: no usage bar, no eject button,
    /// details known in advance (no EFI section in the popover).
    private static func thunderboltBus(_ bus: ThunderboltBusItem) -> StorageVolume {
        let devices: String
        switch bus.devices.count {
        case 0:
            devices = NSLocalizedString("storage.tb.no_devices", value: "No devices connected", comment: "")
        case 1:
            devices = bus.devices[0].name
        default:
            devices = String(
                format: NSLocalizedString("storage.tb.devices_count", value: "%d devices connected", comment: ""),
                bus.devices.count
            )
        }
        var details: [DetailItem] = []
        if let port = bus.port {
            details.append(DetailItem(key: NSLocalizedString("storage.tb.port_key", value: "Port", comment: ""), value: port))
        }
        if let speed = bus.localizedSpeed {
            details.append(DetailItem(key: NSLocalizedString("storage.tb.speed", value: "Speed", comment: ""), value: speed))
        }
        if let vendor = bus.vendor {
            details.append(DetailItem(key: NSLocalizedString("storage.tb.vendor", value: "Vendor", comment: ""), value: vendor))
        }
        if let firmware = bus.firmware {
            details.append(DetailItem(key: NSLocalizedString("storage.tb.firmware", value: "Firmware", comment: ""), value: firmware))
        }
        let devicesKey = NSLocalizedString("storage.tb.devices", value: "Devices", comment: "")
        if bus.devices.isEmpty {
            details.append(DetailItem(key: devicesKey, value: devices))
        } else {
            for (index, device) in bus.devices.enumerated() {
                let extra = [device.vendor, device.localizedSpeed].compactMap { $0 }.joined(separator: " · ")
                details.append(DetailItem(
                    key: index == 0 ? devicesKey : "",
                    value: extra.isEmpty ? device.name : "\(device.name) (\(extra))"
                ))
            }
        }
        return StorageVolume(
            id: bus.id,
            name: bus.name,
            imageName: StorageVolume.thunderboltBusImageName,
            summary: """
                \(bus.name)
                \(bus.localizedSpeed ?? bus.kind) · \(devices)
                """,
            usedFraction: 0,
            baseDetails: [],
            showsUsage: false,
            hardwareDetails: details
        )
    }

    // MARK: Eject

    /// Ejects the whole device behind the volume, like Finder: every volume
    /// on it is unmounted and a disk image is detached.
    /// `NSWorkspace.unmountAndEjectDevice` alone only unmounts an APFS volume
    /// and leaves its image attached, so `diskutil eject` is used on the whole
    /// disk (for APFS, the synthesized container; diskutil also ejects its
    /// physical store).
    nonisolated static func eject(
        mountPoint: String,
        bsdName: String? = nil
    ) async throws {
        // Blocking calls: keep them off the main thread
        try await Task.detached(priority: .userInitiated) {
            if let wholeDisk = bsdName
                ?? wholeDiskBSDName(forVolume: mountPoint)
            {
                try runDiskutilEject(wholeDisk)
            } else {
                try NSWorkspace.shared.unmountAndEjectDevice(
                    at: URL(fileURLWithPath: mountPoint)
                )
            }
        }.value
    }

    nonisolated private static func wholeDiskBSDName(
        forVolume mountPoint: String
    ) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
            let disk = DADiskCreateFromVolumePath(
                kCFAllocatorDefault,
                session,
                URL(fileURLWithPath: mountPoint) as CFURL
            ),
            let whole = DADiskCopyWholeDisk(disk),
            let name = DADiskGetBSDName(whole)
        else { return nil }
        return String(cString: name)
    }

    nonisolated private static func runDiskutilEject(_ bsdName: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["eject", bsdName]
        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        try process.run()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            // diskutil explains the failure (e.g. a volume in use) on stderr
            let message = String(decoding: errorData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(
                domain: "StorageViewModel.eject",
                code: Int(process.terminationStatus),
                userInfo: [
                    NSLocalizedDescriptionKey: message.isEmpty
                        ? "diskutil eject \(bsdName) failed" : message
                ]
            )
        }
    }

    // MARK: Installed system

    /// Operating system installed on a volume.
    private struct InstalledSystem {
        /// First word(s) of the disk icon names: a macOS release ("Sequoia")
        /// "Windows" or "Linux"; "" for an unknown macOS release, so the generic disk
        /// icon is used.
        let iconName: String
        /// Shown in the popover: "macOS Sonoma 14.7 (23H124)",
        /// "Windows 11 (10.0.26100)".
        let description: String
    }

    /// The macOS or Windows installed on a mounted volume; nil when it holds
    /// neither.
    private static func installedSystem(atVolume path: String)
        -> InstalledSystem?
    {
        installedMacOS(atVolume: path) ?? installedWindows(atVolume: path)
    }

    /// macOS installed on a mounted System volume, read from its
    /// SystemVersion.plist.
    private static func installedMacOS(atVolume path: String)
        -> InstalledSystem?
    {
        let plist = URL(fileURLWithPath: path)
            .appendingPathComponent(
                "System/Library/CoreServices/SystemVersion.plist"
            )
        guard let data = try? Data(contentsOf: plist),
            let info = try? PropertyListSerialization.propertyList(
                from: data,
                format: nil
            ) as? [String: Any],
            var version = info["ProductVersion"] as? String
        else { return nil }
        let buildNumber = info["ProductBuildVersion"] as? String
        var name: String
        if HCVersion.isCompatVersion(version) {
            // Read with SYSTEM_VERSION_COMPAT=1 (see HCVersion): the real
            // version comes from a child process without it, or the release
            // from the build number, with no version number.
            if let real = HCVersion.productVersionIgnoringCompat(
                plistPath: plist.path
            ) {
                version = real
                name = diskIconOSName(forProductVersion: real)
            } else {
                version = ""
                name = HCVersion.name(
                    of: HCVersion.macOSVersion(forBuild: buildNumber ?? "")
                )
            }
        } else {
            name = diskIconOSName(forProductVersion: version)
        }
        let build = buildNumber.map { " (\($0))" }
        let words = ["macOS", name, version].filter { !$0.isEmpty }
        return InstalledSystem(
            iconName: name,
            description: words.joined(separator: " ") + (build ?? "")
        )
    }

    /// Release name in the disk icon names, from Snow Leopard (10.6) on.
    private static func diskIconOSName(forProductVersion version: String)
        -> String
    {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.first == 10, parts.count > 1 else {
            return HCVersion.name(
                of: HCVersion.macOSVersion(forProductVersion: version)
            )
        }
        return switch parts[1] {
        case 6: "Snow Leopard"
        case 7: "Lion"
        case 8: "Mountain Lion"
        case 9: "Mavericks"
        case 10: "Yosemite"
        case 11: "El Capitan"
        case 12: "Sierra"
        case 13: "High Sierra"
        case 14: "Mojave"
        case 15: "Catalina"
        case 16: "Big Sur"
        default: ""
        }
    }

    /// Windows installed on a mounted volume (usually NTFS, mounted read-only
    /// by macOS): recognised by its kernel, Windows\System32\ntoskrnl.exe.
    /// The release comes from the version resource of kernel32.dll, which is
    /// much smaller than the kernel.
    private static func installedWindows(atVolume path: String)
        -> InstalledSystem?
    {
        let root = URL(fileURLWithPath: path)
        guard let windows = child(named: "Windows", of: root),
            let system32 = child(named: "System32", of: windows),
            let kernel = child(named: "ntoskrnl.exe", of: system32)
        else { return nil }
        let version =
            child(named: "kernel32.dll", of: system32).flatMap(peFileVersion)
            ?? peFileVersion(kernel)
        guard let version else {
            return InstalledSystem(iconName: "Windows", description: "Windows")
        }
        let release =
            switch (version.major, version.minor) {
            case (10, _): version.build >= 22000 ? "11" : "10"
            case (6, 3): "8.1"
            case (6, 2): "8"
            case (6, 1): "7"
            case (6, 0): "Vista"
            case (5, 1), (5, 2): "XP"
            default: ""
            }
        return InstalledSystem(
            iconName: "Windows",
            description:
                "Windows\(release.isEmpty ? "" : " \(release)") (\(version.major).\(version.minor).\(version.build))"
        )
    }

    /// Linux volume, whatever mounts it on macOS (an FSKit module such as
    /// ExtendFS, Paragon extFS, macFUSE...): recognised by its partition type,
    /// which the driver does not change, or else by its file system name.
    /// The distribution comes from os-release when the volume is a root file
    /// system; a plain data partition gets the icon but no system line.
    private static func installedLinux(
        atVolume path: String,
        description: [String: Any]
    ) -> InstalledSystem? {
        let partitionType =
            (description[kDADiskDescriptionMediaContentKey as String]
                as? String ?? "").uppercased()
        let fileSystem =
            (description[kDADiskDescriptionVolumeKindKey as String]
                as? String ?? "").lowercased()
        let distribution = linuxDistribution(atVolume: path)
        guard
            linuxPartitionTypes.contains(partitionType)
                || linuxFileSystems.contains(where: fileSystem.contains)
                || distribution != nil
        else { return nil }
        return InstalledSystem(iconName: "Linux", description: distribution ?? "")
    }

    /// File system shown in the popover. The ExtendFS app (FSKit) leaves
    /// macOS without a name for its volumes, "Unknown (ExtendFS)" (localized,
    /// e.g. "Desconocido (ExtendFS)"), so they read as "extFS 4 (ExtendFS)",
    /// the name other Linux drivers give.
    private static func fileSystemDescription(_ described: String?) -> String? {
        guard let described,
            let driver = described.range(of: "(ExtendFS)", options: .backwards),
            driver.upperBound == described.endIndex,
            !described[..<driver.lowerBound].localizedCaseInsensitiveContains(
                "ext"
            )
        else { return described }
        return "extFS 4 (ExtendFS)"
    }

    /// GPT partition types of Linux file systems (generic data, and the
    /// root, /usr, /home, /srv and /var types of the Discoverable Partitions
    /// Specification), plus the MBR type 0x83.
    private static let linuxPartitionTypes: Set<String> = [
        "0FC63DAF-8483-4772-8E79-3D69D8477DE4",  // Linux filesystem data
        "44479540-F297-41B2-9AF7-D131D5F0458A",  // root (x86)
        "4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709",  // root (x86-64)
        "69DAD710-2CE4-4E3C-B16C-21A1D49ABED3",  // root (ARM)
        "B921B045-1DF0-41C3-AF44-4C6F280D3FAE",  // root (ARM64)
        "8484680C-9521-48C6-9C11-B0720656F69E",  // /usr (x86-64)
        "B0E01050-EE5F-4390-949A-9101B17104E9",  // /usr (ARM64)
        "933AC7E1-2EB4-4F13-B844-0E14E2AEF915",  // /home
        "3B8F8425-20E0-4F3B-907F-1A25A76F98E8",  // /srv
        "4D21B016-B534-45C2-A9FB-5C16E091FD2D",  // /var
        "7EC6F557-3BC5-4ACA-B293-16EF5DF639D1",  // /var/tmp
        "0X83",  // MBR "Linux" (uppercased "0x83")
    ]

    /// Fragments of the file system names that Linux volumes get from the
    /// drivers that mount them ("ext4", "ExtendFS", "ufsd_ExtFS", "btrfs"...),
    /// for disks whose partition type says nothing (e.g. an MBR disk).
    private static let linuxFileSystems = [
        "ext2", "ext3", "ext4", "extfs", "extendfs", "btrfs", "xfs", "f2fs",
        "reiserfs", "jfs", "nilfs", "bcachefs",
    ]

    /// PRETTY_NAME from os-release ("Ubuntu 24.04.4 LTS"); nil when the
    /// volume holds no Linux root file system. usr/lib/os-release is read
    /// first because etc/os-release is often a symlink to it.
    private static func linuxDistribution(atVolume path: String) -> String? {
        let root = URL(fileURLWithPath: path)
        for relative in ["usr/lib/os-release", "etc/os-release"] {
            guard
                let text = try? String(
                    contentsOf: root.appendingPathComponent(relative),
                    encoding: .utf8
                )
            else { continue }
            var fields: [String: String] = [:]
            for line in text.split(whereSeparator: \.isNewline) {
                let pair = line.split(separator: "=", maxSplits: 1)
                guard pair.count == 2 else { continue }
                fields[String(pair[0]).trimmingCharacters(in: .whitespaces)] =
                    String(pair[1])
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            if let name = fields["PRETTY_NAME"] ?? fields["NAME"],
                !name.isEmpty
            {
                return name
            }
            return "Linux"
        }
        return nil
    }

    /// Item of a folder by name, ignoring case (Windows does not keep a
    /// consistent case: "WINDOWS\system32" on older releases).
    private static func child(named name: String, of folder: URL) -> URL? {
        let exact = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: exact.path) { return exact }
        let items =
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path))
            ?? []
        return items.first { $0.caseInsensitiveCompare(name) == .orderedSame }
            .map { folder.appendingPathComponent($0) }
    }

    /// Product version in the VS_FIXEDFILEINFO of a Windows executable,
    /// found by its signature 0xFEEF04BD.
    private static func peFileVersion(_ url: URL) -> (
        major: Int, minor: Int, build: Int
    )? {
        guard
            let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let range = data.range(of: Data([0xBD, 0x04, 0xEF, 0xFE])),
            range.lowerBound + 24 <= data.endIndex
        else { return nil }
        func dword(_ offset: Int) -> UInt32 {
            let start = range.lowerBound + offset
            return data[start..<start + 4].enumerated().reduce(0) {
                $0 | UInt32($1.element) << (8 * UInt32($1.offset))
            }
        }
        // dwSignature, dwStrucVersion, dwFileVersionMS/LS,
        // dwProductVersionMS (16), dwProductVersionLS (20)
        let versionMS = dword(16)
        let versionLS = dword(20)
        let major = Int(versionMS >> 16)
        guard major > 0 else { return nil }
        return (major, Int(versionMS & 0xFFFF), Int(versionLS >> 16))
    }

    /// The system of every mounted System volume, keyed by its APFS volume
    /// group, so that the "<name> - Data" volume of the same installation
    /// gets the same icon.
    private static func installedSystemByVolumeGroup(
        urls: [URL],
        session: DASession
    ) -> [String: InstalledSystem] {
        var result: [String: InstalledSystem] = [:]
        for url in urls where url.path.hasPrefix("/Volumes/") {
            guard let system = installedMacOS(atVolume: url.path),
                let disk = DADiskCreateFromVolumePath(
                    kCFAllocatorDefault,
                    session,
                    url as CFURL
                ),
                let group = volumeGroupUUID(of: disk)
            else { continue }
            result[group] = system
        }
        return result
    }

    /// APFS volume group shared by the System and Data volumes of one
    /// installation (nil outside a group).
    private static func volumeGroupUUID(of disk: DADisk) -> String? {
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        guard
            let uuid = IORegistryEntryCreateCFProperty(
                media,
                "VolGroupUUID" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? String,
            uuid != "00000000-0000-0000-0000-000000000000"
        else { return nil }
        return uuid
    }

    /// True for volumes whose real mount point is under /System/Volumes
    /// (the Data volume and other APFS system volumes).
    private static func isSystemVolume(_ path: String) -> Bool {
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return false }
        let mountPoint = withUnsafePointer(to: &stats.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                String(cString: $0)
            }
        }
        return mountPoint.hasPrefix("/System/Volumes/")
    }

    /// Walks up the IOService plane from the volume's IOMedia: disk images are
    /// recognised by their IOHDIX driver; a storage device that declares its
    /// "Medium Type" is a physical disk.
    private static func isDiskImageMedia(_ disk: DADisk) -> Bool {
        var entry = DADiskCopyIOMedia(disk)
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0
                || IOObjectConformsTo(entry, "IOHDIXController") != 0
            {
                IOObjectRelease(entry)
                return true
            }
            if let characteristics = IORegistryEntryCreateCFProperty(
                entry,
                "Device Characteristics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
                characteristics["Medium Type"] is String
            {
                IOObjectRelease(entry)
                return false
            }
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
        return false
    }
}
