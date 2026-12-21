//
//  ViewControllerUSB.swift
//  About This Hack
//
//  SwiftUI USB tab: one small card per connected USB device (hubs left out), in
//  the style of the Network tab. A card expands with its chevron to show the
//  port it hangs from (e.g. HS07), how it is attached, vendor, speed and so on.
//  Refreshed whenever a device is connected or disconnected while the tab is shown.
//

import SwiftUI

// MARK: - USB View

struct USBView: View {
    /// Starts with the value pre-warmed at launch (nil while that first
    /// collection is still running), then refreshes on a background thread when
    /// the tab appears and when a device comes or goes.
    @State private var devices: [USBDevice]? = HCUSB.shared.cachedDevices()
    @State private var expandedID: String?

    var body: some View {
        Group {
            if let devices {
                content(devices)
            } else {
                LoadingView()
            }
        }
        .task {
            // Observed from before the first reading, so no change is missed.
            let changes = USBChanges.stream()
            await reload()
            for await _ in changes {
                // A device brings several interfaces and drivers: let it settle.
                try? await Task.sleep(nanoseconds: 700_000_000)
                await reload()
            }
        }
    }

    private func reload() async {
        let fresh = await Task.detached(priority: .userInitiated) {
            HCUSB.shared.refresh()
        }.value
        if fresh != devices {
            devices = fresh
        }
    }

    private func content(_ devices: [USBDevice]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    if devices.isEmpty {
                        Text(
                            NSLocalizedString(
                                "usb.none",
                                comment: "No USB device connected"
                            )
                        )
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .padding(.top, 20)
                    }
                    ForEach(devices) { device in
                        USBDeviceRow(
                            device: device,
                            isExpanded: expandedID == device.id,
                            onToggle: { toggle(device, proxy: proxy) }
                        )
                        .id(device.id)
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            // With scroll bars always visible, the cards would get narrower each
            // time a row expands.
            .scrollIndicators(.never)
            // Keeps the content from scrolling under the title bar, which is
            // transparent in glass windows.
            .padding(.top, 1)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One row expanded at a time, scrolled into view when it does not fit.
    private func toggle(_ device: USBDevice, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedID = expandedID == device.id ? nil : device.id
        }
        guard expandedID == device.id else { return }
        Task {
            // Once the row has its final height.
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(device.id)
            }
        }
    }
}

// MARK: - USB Device Row

private struct USBDeviceRow: View {
    let device: USBDevice
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) { header }
                .buttonStyle(.plain)
            if isExpanded {
                Divider()
                    .opacity(0.5)
                    .padding(.horizontal, 12)
                USBDeviceDetails(device: device)
                    .padding(.vertical, 10)
                    .transition(.opacity)
            }
        }
        .clipped()
        .networkCardBackground(isHovered: isHovered)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: device.kind.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                // "Logitech · HS04"
                Text(
                    [device.vendor, device.port]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                )
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - USB Device Details

/// Details of a device, aligned with its name.
private struct USBDeviceDetails: View {
    let device: USBDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("usb.spec.kind", device.kind.localizedName)
            row("usb.spec.vendor", device.vendor)
            row("usb.spec.port", device.portDescription)
            row("usb.spec.hub", device.hub)
            row("usb.spec.connector", device.connectorName)
            row("usb.spec.attachment", device.attachment)
            row("usb.spec.speed", device.speedDescription)
            row("usb.spec.version", device.usbVersion)
            row("usb.spec.power", device.powerDescription)
            row("usb.spec.ids", device.idString)
        }
        .font(.system(size: 12))
        .padding(.leading, 48)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(NSLocalizedString(key, comment: "USB device detail"))
                    .foregroundColor(.secondary)
                    .frame(width: 150, alignment: .leading)
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
