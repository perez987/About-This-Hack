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

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            PagedCarousel(items: volumes, pageWidth: 320) { volume in
                StorageCard(volume: volume)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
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
                .help(volume.imageTooltip)

            Text(volume.summary)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .help(volume.valueTooltip)

            VStack(spacing: 4) {
                ProgressView(value: volume.usedFraction, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(tintColor)
                    .frame(maxWidth: 260)
                    .help(volume.valueTooltip)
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
    }
}

// MARK: - Model

struct StorageVolume: Identifiable, Sendable {
    /// Mount point ("/" for the startup disk).
    let id: String
    let imageName: String
    /// Two lines: "Name (Location Protocol)" and size / available space.
    let summary: String
    let usedFraction: Double
    let imageTooltip: String
    let valueTooltip: String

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
    private static func imageName(external: Bool, solidState: Bool) -> String {
        let location = external ? "External" : "Internal"
        return
            "\(HCVersion.shared.osName) \(location) \(solidState ? "SSD" : "HDD")"
    }

    /// The startup disk, from the data already collected at launch.
    static func startupVolume() -> StorageVolume {
        let hc = HardwareCollector.shared
        let t = Tooltips.shared
        let osSpecific =
            "\(HCVersion.shared.osName) \(hc.deviceLocation) \(hc.storageType ? "SSD" : "HDD")"
        return StorageVolume(
            id: "/",
            imageName: osSpecific,
            summary: hc.storageData,
            usedFraction: hc.storagePercent,
            imageTooltip: t.startupDiskImagetoolTip,
            valueTooltip: t.storageValuetoolTip
        )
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
            let model =
                (description[kDADiskDescriptionDeviceModelKey as String]
                as? String ?? "")
                .trimmingCharacters(in: .whitespaces)
            let bsdName =
                description[kDADiskDescriptionMediaBSDNameKey as String]
                as? String ?? ""
            let media = mediaInfo(of: disk)
            let isDiskImage =
                media.isDiskImage || rawProtocol == "Disk Image"
                || rawProtocol == "Virtual Interface"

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

            var details = ["Mount Point: \(path)"]
            if let fs = values.volumeLocalizedFormatDescription {
                details.append("File System: \(fs)")
            }
            if !bsdName.isEmpty {
                details.append("Device Identifier: \(bsdName)")
            }
            if !model.isEmpty { details.append("Device Model: \(model)") }
            if !proto.isEmpty { details.append("Protocol: \(proto)") }
            details.append("Device Location: \(location)")
            if !isDiskImage {
                details.append(
                    "Solid State: \(media.isSolidState ? "Yes" : "No")"
                )
            }
            let tooltip = details.joined(separator: "\n")

            let volume = StorageVolume(
                id: path,
                imageName: imageName(
                    external: !isInternal || isDiskImage,
                    solidState: media.isSolidState
                ),
                summary: summary,
                usedFraction: 1 - freeFraction,
                imageTooltip: tooltip,
                valueTooltip: tooltip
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
