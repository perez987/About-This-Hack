//
//  ViewControllerDisplays.swift
//  About This Hack
//
//  SwiftUI Displays tab: shows connected displays with icons, names and resolutions
//

import AppKit
import SwiftUI

// MARK: - Displays View

struct DisplaysView: View {
    @State private var displays: [DisplayInfo] =
        DisplaysViewModel.buildDisplayList()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            displayRow
                .padding(.bottom, 12)
            // Divider()
            HStack {
                Spacer()
                Button(
                    NSLocalizedString(
                        "displays.preferences",
                        comment: "Display Preferences button"
                    )
                ) {
                    openDisplayPreferences()
                }
                Spacer()
            }
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            displays = await DisplaysViewModel.refreshDisplayList()
            // Test 2 displays while having only one physical screen, comment out the block after the test.
//            displays += displays.map {
//                DisplayInfo(
//                    name: $0.name + " HG",
//                    resolution: $0.resolution,
//                    refreshRate: $0.refreshRate,
//                    connection: $0.connection,
//                    image: $0.image
//                )
//            }
        }
        // Re-fetch display list whenever the screen configuration changes (e.g.
        // AirPlay or Sidecar connects / disconnects while the tab is already open).
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didChangeScreenParametersNotification
            )
        ) { _ in
            Task {
                displays = await DisplaysViewModel.refreshDisplayList()
            }
        }
    }

    // MARK: - Displays Row

    // No ScrollView here: a horizontal scroll view whose content width follows
    // the detail panel width made its scroller flash while the sidebar
    // animated. The displays are shown one at a time in a carousel with
    // chevrons, page dots and a swipe gesture (hidden for a single display).
    @ViewBuilder
    private var displayRow: some View {
        if displays.isEmpty {
            Text(
                NSLocalizedString("displays.none", comment: "No displays found")
            )
            .foregroundColor(.secondary)
        } else {
            PagedCarousel(items: displays, pageWidth: 280) { info in
                DisplayCard(info: info)
            }
        }
    }

    private func openDisplayPreferences() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.displays"
        ) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Display Card

private struct DisplayCard: View {
    let info: DisplayInfo
    @State private var showPopover = false

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: info.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 200)

            Text(info.name)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: 120)
            if !info.resolution.lines.isEmpty {
                Text(info.resolution.lines.joined(separator: "\n"))
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .lineLimit(2)
                    .frame(maxWidth: 230)
            }

            if !info.refreshRate.isEmpty {
                Text(info.refreshRate)
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(maxWidth: 120)
            }

            if !info.connection.isEmpty {
                Text(info.connection)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(maxWidth: 140)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.1), radius: 6, x: 0, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .linkPointer()
        .onTapGesture { showPopover.toggle() }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            DisplayDetailsPopover(info: info)
        }
    }
}

// MARK: - Display Details Popover

private struct DisplayDetailsPopover: View {
    let info: DisplayInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: info.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                Text(info.name)
                    .font(.system(size: 13, weight: .bold))
            }

            Divider()

            if info.details.isEmpty {
                Text(
                    NSLocalizedString(
                        "displays.no_additional_info",
                        comment: "No system_profiler data for this display"
                    )
                )
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            } else {
                DetailsGrid(items: info.details)
            }

            if !info.gpuDetails.isEmpty {
                Divider()
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 20, height: 20)
                    Text(
                        NSLocalizedString(
                            "gpu.section_title",
                            comment: "Graphics section title in the display popover"
                        )
                    )
                    .font(.system(size: 13, weight: .bold))
                }

                DetailsGrid(items: info.gpuDetails)
            }
        }
        .padding(16)
        .frame(minWidth: 340, maxWidth: 420)
    }
}

// MARK: - Details Grid (shared by the Displays and Storage popovers)

struct DetailItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    let key: String
    let value: String
}

/// Two-column "Key: Value" grid used in the card popovers.
struct DetailsGrid: View {
    let items: [DetailItem]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(items) { item in
                GridRow {
                    Text(item.key + ":")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .gridColumnAlignment(.trailing)
                    Text(item.value)
                        .font(.system(size: 12))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .gridColumnAlignment(.leading)
                }
            }
        }
    }
}

// MARK: - Pointing-hand cursor over clickable cards

extension View {
    /// Pointing-hand cursor while hovering, as for a link.
    func linkPointer() -> some View {
        modifier(LinkPointerModifier())
    }
}

private struct LinkPointerModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            // Managed by SwiftUI: AppKit subviews (the linear ProgressView
            // of the Storage card) reset a pushed NSCursor.
            content.pointerStyle(.link)
        } else {
            content.onHover { inside in
                if inside {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
        }
    }
}

// MARK: - Display Info Model

struct DisplayInfo: Identifiable {
    let id: UUID
    let name: String
    let resolution: DisplayResolution
    let refreshRate: String
    /// Localized connection type ("HDMI", "Built-in Display"…), empty when unknown.
    let connection: String
    let image: NSImage
    /// system_profiler data of the display and of its GPU (details popover).
    let details: [DetailItem]
    let gpuDetails: [DetailItem]

    init(
        id: UUID = UUID(),
        name: String,
        resolution: DisplayResolution,
        refreshRate: String,
        connection: String = "",
        image: NSImage,
        details: [DetailItem] = [],
        gpuDetails: [DetailItem] = []
    ) {
        self.id = id
        self.name = name
        self.resolution = resolution
        self.refreshRate = refreshRate
        self.connection = connection
        self.image = image
        self.details = details
        self.gpuDetails = gpuDetails
    }
}

// MARK: - View Model

enum DisplaysViewModel {
    static func buildDisplayList() -> [DisplayInfo] {
        let collector = HardwareCollector.shared
        let screens = NSScreen.screens
        // Recompute the count at call-time rather than relying on the stored
        // numberOfDisplays (which is fixed at startup).  This ensures that an
        // AirPlay or Sidecar display that was connected AFTER app launch but
        // BEFORE the async refresh completes is still reflected in the initial
        // synchronous render, because NSScreen.screens already includes it.
        let count = max(collector.displayNames.count, screens.count)
        guard count > 0 else { return [] }
        var result: [DisplayInfo] = []

        for i in 0..<count {
            // Prefer system_profiler data; fall back to NSScreen for displays that
            // appear in NSScreen but were not reported by system_profiler (e.g., when
            // the AirPlay/Sidecar section uses shallower indentation than expected and
            // the parser couldn't pick it up, or on future macOS versions that change
            // the output format).
            let screen = element(screens, at: i)

            let rawName =
                element(collector.displayNames, at: i)
                ?? screen?.localizedName
                ?? "Display \(i + 1)"

            let resolution =
                element(collector.displayRes, at: i)
                ?? screen.map(DisplayResolution.init(screen:))
                ?? DisplayResolution(pixels: "", interface: "", isRetina: false)

            let rawRefreshRate: String
            if let rate = element(collector.displayRefreshRates, at: i) {
                rawRefreshRate = rate
            } else if let screen {
                let hz = Int(screen.maximumFramesPerSecond)
                rawRefreshRate = hz > 0 ? "\(hz) Hz" : ""
            } else {
                rawRefreshRate = ""
            }

            let trimName = trimDisplayName(rawName)
            result.append(
                DisplayInfo(
                    name: trimName,
                    resolution: resolution,
                    refreshRate: rawRefreshRate,
                    connection: localizedConnection(
                        element(collector.displayConnections, at: i) ?? ""
                    ),
                    image: displayImage(
                        for: trimName,
                        rawName: rawName,
                        index: i,
                        hasBuiltIn: collector.hasBuiltInDisplay
                    ),
                    details: detailItems(
                        element(collector.displayDetails, at: i) ?? []
                    ),
                    gpuDetails: detailItems(
                        element(collector.displayGPUDetails, at: i) ?? []
                    )
                )
            )
        }
        return result
    }

    static func refreshDisplayList() async -> [DisplayInfo] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                HardwareCollector.shared.refreshDisplayData()
                continuation.resume(returning: buildDisplayList())
            }
        }
    }
}

// MARK: - Helpers

extension DisplaysViewModel {
    private static func element<T>(_ array: [T], at index: Int) -> T? {
        array.indices.contains(index) ? array[index] : nil
    }

    /// Name without parentheses, cut after the first "display" found
    /// anywhere in it ("LG HDR 4K Display Something" -> "LG HDR 4K Display").
    private static func trimDisplayName(_ name: String) -> String {
        let cleanName = removeParentheses(name)
        guard
            let range = cleanName.range(of: "display", options: .caseInsensitive)
        else { return cleanName }
        return String(cleanName[..<range.upperBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Turns a connection token from HardwareCollector into a localized label.
    private static func localizedConnection(_ token: String) -> String {
        switch token {
        case "builtin":
            NSLocalizedString(
                "displays.connection.builtin",
                comment: "Built-in display connection"
            )
        case "hdmi":
            NSLocalizedString(
                "displays.connection.hdmi",
                comment: "HDMI connection"
            )
        case "displayport":
            NSLocalizedString(
                "displays.connection.displayport",
                comment: "DisplayPort connection"
            )
        case "dvi":
            NSLocalizedString(
                "displays.connection.dvi",
                comment: "DVI connection"
            )
        case "vga":
            NSLocalizedString(
                "displays.connection.vga",
                comment: "VGA connection"
            )
        case "svideo":
            NSLocalizedString(
                "displays.connection.svideo",
                comment: "S-Video connection"
            )
        case "thunderbolt":
            NSLocalizedString(
                "displays.connection.thunderbolt",
                comment: "Thunderbolt connection"
            )
        case "airplay":
            NSLocalizedString(
                "displays.connection.airplay",
                comment: "AirPlay connection"
            )
        case "sidecar":
            NSLocalizedString(
                "displays.connection.sidecar",
                comment: "Sidecar connection"
            )
        default:
            ""
        }
    }

    /// Localized items from system_profiler "Key: Value" lines.
    private static func detailItems(_ lines: [String]) -> [DetailItem] {
        lines.compactMap { line in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            return DetailItem(
                key: localizedDetailKey(
                    parts[0].trimmingCharacters(in: .whitespaces)
                ),
                value: localizedDetailValue(value)
            )
        }
    }

    private static func localizedDetailKey(_ rawKey: String) -> String {
        let key: String? =
            switch rawKey {
            // Display keys
            case "Resolution": "display.key.resolution"
            case "UI Looks like": "display.key.ui_looks_like"
            case "Main Display": "display.key.main_display"
            case "Mirror": "display.key.mirror"
            case "Mirror Status": "display.key.mirror_status"
            case "Online": "display.key.online"
            case "Rotation": "display.key.rotation"
            case "Automatically Adjust Brightness": "display.key.auto_brightness"
            case "Television": "display.key.television"
            case "Connection Type": "display.key.connection_type"
            case "Framebuffer Depth": "display.key.framebuffer_depth"
            case "Display Serial Number": "display.key.serial_number"
            case "Display Type": "display.key.display_type"
            case "Adapter Type": "display.key.adapter_type"
            case "Adapter Firmware Version": "display.key.adapter_firmware"
            case "Ambient Brightness Enabled": "display.key.ambient_brightness"
            case "True Tone": "display.key.true_tone"
            case "HDR": "display.key.hdr"
            case "Refresh Rate": "display.key.refresh_rate"
            // GPU keys
            case "Chipset Model": "gpu.key.chipset_model"
            case "Type": "gpu.key.type"
            case "Bus": "gpu.key.bus"
            case "Slot": "gpu.key.slot"
            case "PCIe Lane Width": "gpu.key.pcie_lane_width"
            case "Total Number of Cores": "gpu.key.cores"
            case "Vendor": "gpu.key.vendor"
            case "Metal Support": "gpu.key.metal"
            case "VRAM (Total)", "VRAM (Dynamic, Max)": "gpu.key.vram"
            case "Device ID": "gpu.key.device_id"
            case "Revision ID": "gpu.key.revision_id"
            case "ROM Revision": "gpu.key.rom_revision"
            case "VBIOS Version": "gpu.key.vbios_version"
            case "EFI Driver Version": "gpu.key.efi_driver"
            case "Automatic Graphics Switching": "gpu.key.auto_switching"
            case "GPU Ejectable": "gpu.key.ejectable"
            case "gMux Version": "gpu.key.gmux_version"
            default: nil
            }
        guard let key else { return rawKey }
        return NSLocalizedString(key, value: rawKey, comment: "")
    }

    private static func localizedDetailValue(_ rawValue: String) -> String {
        let key: String? =
            switch rawValue {
            case "Yes": "display.val.yes"
            case "No": "display.val.no"
            case "Off": "display.val.off"
            case "On": "display.val.on"
            case "Supported": "display.val.supported"
            case "Built-In", "Built-in": "display.val.built_in"
            case "External": "display.val.external"
            case "Hardware Mirror": "display.val.hardware_mirror"
            case "Software Mirror": "display.val.software_mirror"
            default: nil
            }
        guard let key else { return rawValue }
        return NSLocalizedString(key, value: rawValue, comment: "")
    }

    /// Removes every "(...)" group and the whitespace left at the ends.
    private static func removeParentheses(_ text: String) -> String {
        text.replacingOccurrences(
            of: "\\([^)]+\\)",
            with: "",
            options: .regularExpression
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func displayImage(
        for name: String,
        rawName: String,
        index: Int,
        hasBuiltIn: Bool
    ) -> NSImage {
        let lowerName = name.lowercased()
        let lowerRawName = rawName.lowercased()

        // System icon in case the asset is not found in the bundle
        let fallbackImage =
            NSImage(systemSymbolName: "display", accessibilityDescription: nil)
            ?? NSImage()

        // The first display is built-in: iMac or MacBook
        if index == 0 && hasBuiltIn {
            let imageName =
                lowerName.contains("imac")
                ? genericImacImageNameForCurrentOS()
                : genericMacBookImageNameForCurrentOS()

            return NSImage(named: imageName) ?? fallbackImage
        }

        // External displays or Sidecar/AirPlay (iPad) — check both trimmed and raw name
        // because "AirPlay" / "Sidecar" may appear only inside parentheses in the raw name
        // and removeParentheses() strips them before displayImage receives the trimmed name.
        let isIPad = ["sidecar", "airplay"].contains { keyword in
            lowerName.contains(keyword) || lowerRawName.contains(keyword)
        }
        if isIPad {
            return NSImage(named: "iPad") ?? fallbackImage
        }

        return NSImage(named: genericLCDImageNameForCurrentOS())
            ?? fallbackImage
    }

    // MARK: - OS Version Mapping

    // Commented out since it enlarges the app build too much

    private static func genericImacImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericImacBigSur"
        //        case .monterey:
        //            return "genericImacMonterey"
        //        case .ventura:
        //            return "genericImacVentura"
        //        case .sonoma:
        //            return "genericImacSonoma"
        //        case .sequoia:
        //            return "genericImacSequoia"
        //        case .tahoe:
        //            return "genericImacTahoe"
        //        case .goldengate:
        //            return "genericImacGoldenGate"
        //        case .unknown:
        //            return "genericImac"
        //        }
        "genericImac"
    }

    private static func genericLCDImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericLCDBigSur"
        //        case .monterey:
        //            return "genericLCDMonterey"
        //        case .ventura:
        //            return "genericLCDVentura"
        //        case .sonoma:
        //            return "genericLCDSonoma"
        //        case .sequoia:
        //            return "genericLCDSequoia"
        //        case .tahoe:
        //            return "genericLCDTahoe"
        //        case .goldengate:
        //            return "genericLCDGoldenGate"
        //        case .unknown:
        //            return "genericLCD"
        //        }
        "genericLCD"
    }

    private static func genericMacBookImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericMacBookBigSur"
        //        case .monterey:
        //            return "genericMacBookMonterey"
        //        case .ventura:
        //            return "genericMacBookVentura"
        //        case .sonoma:
        //            return "genericMacBookSonoma"
        //        case .sequoia:
        //            return "genericMacBookSequoia"
        //        case .tahoe:
        //            return "genericMacBookTahoe"
        //        case .goldengate:
        //            return "genericMacBookGoldenGate"
        //        case .unknown:
        //            return "genericMacBook"
        //        }
        "genericMacBook"
    }
}
