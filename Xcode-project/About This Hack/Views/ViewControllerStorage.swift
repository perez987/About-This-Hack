//
//  ViewControllerStorage.swift
//  About This Hack
//
//  SwiftUI Storage tab: one card per mounted local volume (startup disk first)
//  with disk icon, capacity info and usage progress bar. Two or more volumes
//  are shown one at a time in a carousel (PagedCarousel, ViewControllerDisplays.swift).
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
        // Follow volumes being mounted or ejected while the tab is open.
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
    }

    private func reload() async {
        let others = await StorageViewModel.otherVolumes()
        let updated = [volumes[0]] + others
        if updated.map(\.id) != volumes.map(\.id) {
            volumes = updated
        }
    }
}

// MARK: - Storage Card

private struct StorageCard: View {
    let volume: StorageVolume
    @Binding var cachedDetails: [DetailItem]?
    @State private var showPopover = false
    @State private var isEjecting = false
    @State private var ejectError: String?

    private var tintColor: Color {
        if volume.usedFraction >= 0.9 { return .red }
        if volume.usedFraction >= 0.75 { return .orange }
        return .accentColor
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: volume.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)
                .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)

            Text(volume.summary)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 4) {
                ProgressView(value: volume.usedFraction, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(tintColor)
                    .frame(maxWidth: 260)
                HStack {
                    Spacer()
                    Text(
                        String(
                            format: "%.0f%%",
                            min(volume.usedFraction * 100, 100)
                        )
                    )
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(.primary)
                }
                .frame(maxWidth: 260)
            }
        }
        .contentShape(Rectangle())
        .linkPointer()
        .onTapGesture { showPopover.toggle() }
        .overlay(alignment: .topTrailing) {
            if volume.isEjectable {
                EjectButton(isEjecting: isEjecting, action: eject)
            }
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            StorageDetailsPopover(
                volume: volume,
                cachedDetails: $cachedDetails
            )
        }
        .alert(
            String(
                format: NSLocalizedString(
                    "storage.eject_error_title",
                    comment: "Eject failed alert title"
                ),
                volume.name
            ),
            isPresented: Binding(
                get: { ejectError != nil },
                set: { if !$0 { ejectError = nil } }
            )
        ) {
            // No actions: SwiftUI adds a localized OK button
        } message: {
            Text(ejectError ?? "")
        }
    }

    private func eject() {
        guard !isEjecting else { return }
        isEjecting = true
        showPopover = false
        Task {
            do {
                // On success the unmount notification removes this card
                try await StorageViewModel.eject(mountPoint: volume.id)
            } catch {
                ejectError = error.localizedDescription
            }
            isEjecting = false
        }
    }
}

// MARK: - Eject Button

private struct EjectButton: View {
    let isEjecting: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if isEjecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundColor(.primary.opacity(isHovering ? 0.95 : 0.65))
            .frame(width: 26, height: 26)
            .background(
                Circle().fill(Color.primary.opacity(isHovering ? 0.18 : 0.07))
            )
            .overlay(
                Circle().stroke(
                    Color.primary.opacity(isHovering ? 0.3 : 0.12),
                    lineWidth: 1
                )
            )
            .scaleEffect(isHovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isEjecting)
        .help(NSLocalizedString("storage.eject", comment: "Eject button"))
        .onHover { isHovering = $0 }
    }
}

// MARK: - Storage Details Popover

private struct StorageDetailsPopover: View {
    let volume: StorageVolume
    @Binding var cachedDetails: [DetailItem]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: volume.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                Text(volume.name)
                    .font(.system(size: 13, weight: .bold))
            }

            Divider()

            DetailsGrid(items: volume.baseDetails + (cachedDetails ?? []))

            if cachedDetails == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(
                        NSLocalizedString(
                            "loading.data.message",
                            comment: "Loading data"
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
        .task {
            guard cachedDetails == nil else { return }
            let mountPoint = volume.id
            let details = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.inspect(mountPoint: mountPoint)
            }.value
            cachedDetails = details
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

    var image: NSImage {
        NSImage(named: imageName)
            ?? NSImage(named: imageName.hasSuffix("HDD") ? "HDD" : "SSD")
            ?? NSImage()
    }
}

// MARK: - View Model

enum StorageViewModel {
    /// Disk icon name, e.g. "Sequoia External SSD"; StorageVolume.image falls
    /// back to the generic "SSD" / "HDD" when the OS-specific set is missing.
    /// `osName` is the system installed on the volume, a macOS release or
    /// "Windows" or "Linux" (nil when it holds none: the running release is used).
    private static func imageName(
        external: Bool,
        solidState: Bool,
        osName: String? = nil
    ) -> String {
        let location = external ? "External" : "Internal"
        return
            "\(osName ?? HCVersion.shared.osName) \(location) \(solidState ? "SSD" : "HDD")"
    }

    /// The startup disk, from the data already collected at launch.
    static func startupVolume() -> StorageVolume {
        let hc = HardwareCollector.shared
        let osSpecific =
            "\(HCVersion.shared.osName) \(hc.deviceLocation) \(hc.storageType ? "SSD" : "HDD")"
        let root = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeNameKey, .volumeLocalizedFormatDescriptionKey,
        ])
        return StorageVolume(
            id: "/",
            name: root?.volumeName ?? HCStartupDisk.shared.getStartupDisk(),
            imageName: osSpecific,
            summary: hc.storageData,
            usedFraction: hc.storagePercent,
            baseDetails: baseDetails(
                mountPoint: "/",
                fileSystem: root?.volumeLocalizedFormatDescription,
                protocol: hc.deviceProtocol,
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

        var found: [(volume: StorageVolume, external: Bool, image: Bool)] = []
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

            let isInternal =
                description[kDADiskDescriptionDeviceInternalKey as String]
                as? Bool ?? false
            let rawProtocol =
                description[kDADiskDescriptionDeviceProtocolKey as String]
                as? String ?? ""
            let media = mediaInfo(of: disk)
            let isDiskImage =
                media.isDiskImage || rawProtocol == "Disk Image"
                || rawProtocol == "Virtual Interface"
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
            let sizeGB = Double(total) / 1_000_000_000
            let freeGB = Double(free) / 1_000_000_000
            let freeFraction = Double(free) / Double(total)
            let available = NSLocalizedString(
                "storage.available",
                comment: "Available storage label"
            )
            let summary = """
                \(name) (\(proto.isEmpty ? location : "\(location) \(proto)"))
                \(String(format: "%.2f", sizeGB)) GB (\(String(format: "%.2f", freeGB)) GB \(available) - \(String(format: "%.2f", freeFraction * 100))%)
                """

            let system =
                installedSystem(atVolume: path)
                ?? volumeGroupUUID(of: disk).flatMap { installedByGroup[$0] }
                ?? installedLinux(atVolume: path, description: description)
            let volume = StorageVolume(
                id: path,
                name: name,
                imageName: imageName(
                    external: !isInternal || isDiskImage,
                    solidState: media.isSolidState,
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
                    protocol: proto,
                    system: system?.description
                )
            )
            found.append((volume, !isInternal, isDiskImage))
        }

        // Internal volumes, then external disks, then disk images.
        return found.sorted {
            let a = $0.image ? 2 : ($0.external ? 1 : 0)
            let b = $1.image ? 2 : ($1.external ? 1 : 0)
            if a != b { return a < b }
            return $0.volume.id.localizedStandardCompare($1.volume.id)
                == .orderedAscending
        }.map(\.volume)
    }

    // MARK: Eject

    /// Ejects the whole device behind the volume, like Finder: every volume
    /// on it is unmounted and a disk image is detached.
    /// `NSWorkspace.unmountAndEjectDevice` alone only unmounts an APFS volume
    /// and leaves its image attached, so `diskutil eject` is used on the whole
    /// disk (for APFS, the synthesized container; diskutil also ejects its
    /// physical store).
    nonisolated static func eject(mountPoint: String) async throws {
        // Blocking calls: keep them off the main thread
        try await Task.detached(priority: .userInitiated) {
            if let wholeDisk = wholeDiskBSDName(forVolume: mountPoint) {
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
            let version = info["ProductVersion"] as? String
        else { return nil }
        let name = diskIconOSName(forProductVersion: version)
        let build = (info["ProductBuildVersion"] as? String).map { " (\($0))" }
        return InstalledSystem(
            iconName: name,
            description:
                "macOS\(name.isEmpty ? "" : " \(name)") \(version)\(build ?? "")"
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
    /// recognised by their IOHDIX driver, SSD/HDD by the "Medium Type" the
    /// storage device declares (no declaration counts as solid state, as for
    /// most USB flash drives).
    private static func mediaInfo(of disk: DADisk) -> (
        isSolidState: Bool, isDiskImage: Bool
    ) {
        var entry = DADiskCopyIOMedia(disk)
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0
                || IOObjectConformsTo(entry, "IOHDIXController") != 0
            {
                IOObjectRelease(entry)
                return (true, true)
            }
            if let characteristics = IORegistryEntryCreateCFProperty(
                entry,
                "Device Characteristics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
                let medium = characteristics["Medium Type"] as? String
            {
                IOObjectRelease(entry)
                return (medium != "Rotational", false)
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
        return (true, false)
    }
}
