//
//  StorageDetailsPopover.swift
//  About This Hack
//
//  Details popover of a Storage card: hardware data and EFI partition controls.
//

import AppKit
import SwiftUI

// MARK: - Storage Details Popover

struct StorageDetailsPopover: View {
    let volume: StorageVolume
    @Binding var cachedDetails: [DetailItem]?

    @State private var efiInfo: EFIPartitionInfo?
    @State private var isProcessingEFI = false
    @State private var efiError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: volume.image)
                    .resizable()
                    // Tints only template images: the SF Symbol of a Thunderbolt bus
                    .foregroundStyle(Color.accentColor)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                Text(volume.name)
                    .font(.system(size: 13, weight: .bold))
            }

            Divider()

            DetailsGrid(
                items: volume.baseDetails
                    + (volume.hardwareDetails ?? cachedDetails ?? [])
            )

            if volume.hardwareDetails == nil, cachedDetails == nil {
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

            // Only when the disk has an EFI partition
            if let efi = efiInfo {
                Divider()
                    .padding(.top, 2)
                efiSection(efi)
            }
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
        .task {
            // Optical drives: details known in advance, no EFI partition
            guard volume.hardwareDetails == nil else { return }
            let mountPoint = volume.id
            efiInfo = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.efiPartition(forMountPoint: mountPoint)
            }.value

            guard cachedDetails == nil else { return }
            let details = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.inspect(mountPoint: mountPoint)
            }.value
            cachedDetails = details
        }
    }

    // MARK: - EFI Partition

    @ViewBuilder
    private func efiSection(_ efi: EFIPartitionInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "internaldrive")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(width: 20)

            Text("EFI (\(efi.bsdName))")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)

            Spacer()

            if let mountPath = efi.mountPoint {
                Button {
                    NSWorkspace.shared.selectFile(
                        nil,
                        inFileViewerRootedAtPath: mountPath
                    )
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(
                    NSLocalizedString(
                        "storage.efi.open_finder",
                        value: "Show in Finder",
                        comment: "Open the mounted EFI partition in Finder"
                    )
                )
            }

            Button {
                toggleEFI(efi)
            } label: {
                HStack(spacing: 4) {
                    if isProcessingEFI {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(
                        efi.isMounted
                            ? NSLocalizedString(
                                "storage.efi.unmount",
                                value: "Unmount EFI",
                                comment: "Unmount EFI partition button"
                            )
                            : NSLocalizedString(
                                "storage.efi.mount",
                                value: "Mount EFI",
                                comment: "Mount EFI partition button"
                            )
                    )
                    .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isProcessingEFI)
        }

        if let efiError {
            Text(efiError)
                .font(.system(size: 11))
                .foregroundColor(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggleEFI(_ efi: EFIPartitionInfo) {
        guard !isProcessingEFI else { return }
        isProcessingEFI = true
        efiError = nil
        let mountPoint = volume.id
        Task {
            do {
                if efi.isMounted {
                    try await StorageHardwareInspector.unmountEFI(efi)
                } else {
                    try await StorageHardwareInspector.mountEFI(efi)
                }
            } catch is CancellationError {
                // Password dialog cancelled: nothing to report
            } catch {
                efiError = error.localizedDescription
            }
            efiInfo = await Task.detached(priority: .userInitiated) {
                StorageHardwareInspector.efiPartition(forMountPoint: mountPoint)
            }.value
            isProcessingEFI = false
        }
    }
}
