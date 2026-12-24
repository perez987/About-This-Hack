//
//  WindowController.swift
//  About This Hack
//
//  Shared observable state for the SwiftUI-based main interface.
//

import Foundation
import SwiftUI

// MARK: - Navigation Sections

enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case displays
    case storage
    case audio
    case network
    case bluetooth
    case usb
    case temperatures
    case thunderbolt
    case support

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .overview:
            NSLocalizedString("segment.title.overview", comment: "Overview")
        case .displays:
            NSLocalizedString("segment.title.displays", comment: "Displays")
        case .storage:
            NSLocalizedString("segment.title.storage", comment: "Storage")
        case .audio:
            NSLocalizedString("segment.title.audio", comment: "Audio")
        case .network:
            NSLocalizedString("segment.title.network", comment: "Network")
        case .bluetooth:
            NSLocalizedString("segment.title.bluetooth", comment: "Bluetooth")
        case .usb:
            NSLocalizedString("segment.title.usb", comment: "USB")
        case .temperatures:
            AppState.shared.isRealMac
                ? NSLocalizedString("segment.title.temperatures", comment: "Temperatures")
                : NSLocalizedString("segment.title.sensors", comment: "Temperatures tab on Hackintoshes")
        case .thunderbolt:
            NSLocalizedString("segment.title.thunderbolt", comment: "Thunderbolt")
        case .support:
            NSLocalizedString("segment.title.support", comment: "Support")
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "info.circle"
        case .displays: "display"
        case .storage: "internaldrive"
        case .audio: "waveform.circle"
        case .network: "network"
        case .bluetooth: "antenna.radiowaves.left.and.right"  // sidebar draws BluetoothSidebarIcon instead
        case .usb: "cable.connector"
        case .temperatures: "thermometer.medium"
        case .thunderbolt: "bolt.circle"
        case .support: "questionmark.circle"
        }
    }

    var tooltip: String {
        switch self {
        case .overview:
            NSLocalizedString("segment.tooltip.overview", comment: "Overview tooltip")
        case .displays:
            NSLocalizedString("segment.tooltip.displays", comment: "Displays tooltip")
        case .storage:
            NSLocalizedString("segment.tooltip.storage", comment: "Storage tooltip")
        case .audio:
            AppState.shared.shouldShowAudioTab
                ? NSLocalizedString("segment.tooltip.audio", comment: "Audio tooltip")
                : NSLocalizedString("segment.tooltip.audio.mac", comment: "Audio tooltip on real Macs")
        case .network:
            NSLocalizedString("segment.tooltip.network", comment: "Network tooltip")
        case .bluetooth:
            NSLocalizedString("segment.tooltip.bluetooth", comment: "Bluetooth tooltip")
        case .usb:
            NSLocalizedString("segment.tooltip.usb", comment: "USB tooltip")
        case .temperatures:
            AppState.shared.isRealMac
                ? NSLocalizedString("segment.tooltip.temperatures", comment: "Temperatures tooltip")
                : NSLocalizedString("segment.tooltip.sensors", comment: "Temperatures tooltip on Hackintoshes")
        case .thunderbolt:
            NSLocalizedString("segment.tooltip.thunderbolt", comment: "Thunderbolt tooltip")
        case .support:
            NSLocalizedString("segment.tooltip.support", comment: "Support tooltip")
        }
    }
}

// MARK: - App State

/// Shared observable state used by both AppDelegate (menu actions) and ContentView (navigation).
class AppState: ObservableObject {
    nonisolated(unsafe) static let shared = AppState()
    static let hackintoshAudioDrivers: Set<String> = [
        "AppleALC", "SimpleHDA", "HDAUniversal", "IOAudioHDA", "VoodooHDA", "USB",
        "eqMac", "HDMI", "DisplayPort",
    ]
    /// The drivers of `hackintoshAudioDrivers` that only exist on Hackintoshes.
    /// USB, eqMac, HDMI and DisplayPort audio are just as common on real Macs.
    static let hackintoshOnlyAudioDrivers: Set<String> = [
        "AppleALC", "SimpleHDA", "HDAUniversal", "IOAudioHDA", "VoodooHDA",
    ]

    @Published var selectedSection: AppSection? = .overview {
        didSet {
            guard selectedSection != oldValue else { return }
            // Raw values are single lowercase words: "overview" → "Overview".
            let tabName = selectedSection?.rawValue.capitalized ?? "Unknown"
            print("Switched to tab: \(tabName)")
        }
    }

    @Published var isDataLoaded = false {
        didSet {
            if isDataLoaded, !oldValue {
                print("Hardware data loaded")
                if selectedSection == .audio, !isAudioTabVisible {
                    selectedSection = .overview
                }
                if selectedSection == .temperatures, !isTemperaturesTabVisible {
                    selectedSection = .overview
                }
                if !shouldShowAudioTab, isRealMac {
                    HCAudioDevices.shared.prewarmInBackground()
                }
            }
        }
    }

    @Published var isSidebarVisible: Bool = true
    @Published private(set) var overviewData: OverviewSnapshot?

    /// True when audio codec data is available. Evaluated lazily after data loads.
    /// Unavailable until audio detection has finished on the background thread.
    var hasAudioData: Bool {
        guard isDataLoaded else { return false }
        let info = HCAudio.shared.getAudioInfo()
        return !info.vendorName.isEmpty || !info.codecName.isEmpty
            || !info.layoutId.isEmpty
    }

    private nonisolated(unsafe) static var didPrintRealMac = false
    private static func printRealMacOnce() {
        guard !didPrintRealMac else { return }
        didPrintRealMac = true
        print("Real Mac: audio devices tab")
    }

    /// True when running on a Hackintosh (OpenCore without OCLP, or Clover).
    /// Unavailable until bootloader and audio detection have finished.
    var isHackintosh: Bool {
        guard isDataLoaded else { return false }
        let bootloader = HCBootloader.shared.getBootloader().trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let normalizedBootloader = bootloader.lowercased()

        if normalizedBootloader.hasPrefix("clover") {
            return true
        }
        if normalizedBootloader.hasPrefix("opencore") {
            if FileManager.default.fileExists(
                atPath: InitGlobVar.oclpXmlFilePath
            ) {
                let driver = HCAudio.shared.getAudioInfo().driver
                // OpenCore + OCLP can mean either a real Mac patched for newer macOS
                // compatibility, or a Hackintosh that uses OCLP for driver patches
                // (e.g. audio, WiFi on Sonoma). Treat as Hackintosh when AppleALC,
                // SimpleHDA, HDAUniversal, IOAudioHDA, VoodooHDA, USB, eqMac, HDMI, or
                // DisplayPort audio is detected as the default output.
                return AppState.hackintoshAudioDrivers.contains(driver)
            }
            return true
        }

        // Apple Silicon is always a real Mac, whatever its audio output.
        if normalizedBootloader.hasPrefix("apple iboot") {
            AppState.printRealMacOnce()
            return false
        }

        // Fallback for OpenCore systems where bootloader detection failed (reported
        // as Apple UEFI): an audio driver that only exists on Hackintoshes
        // (AppleALC / SimpleHDA / HDAUniversal / IOAudioHDA / VoodooHDA) means this
        // is not a stock Apple boot path. USB, eqMac, HDMI and DisplayPort audio
        // do not count: real Macs use them too.
        let driver = HCAudio.shared.getAudioInfo().driver
        if AppState.hackintoshOnlyAudioDrivers.contains(driver) {
            return true
        }

        // Apple UEFI → real Mac
        if normalizedBootloader.hasPrefix("apple uefi") {
            AppState.printRealMacOnce()
        }
        return false
    }

    /// `isHackintosh`, answered early (from the Overview snapshot's bootloader) when
    /// the bootloader alone settles it: Clover, or OpenCore without OCLP. OpenCore
    /// with OCLP needs audio detection, so it stays false until data has loaded.
    /// Never true early where `isHackintosh` will end up false.
    var isHackintoshEarly: Bool {
        if isDataLoaded { return isHackintosh }
        let bootloader =
            overviewData?.bootloader
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            ?? ""
        if bootloader.hasPrefix("clover") { return true }
        if bootloader.hasPrefix("opencore") {
            return !FileManager.default.fileExists(
                atPath: InitGlobVar.oclpXmlFilePath
            )
        }
        return false
    }

    /// True on a real Mac, where the Mac versions of the Temperatures and Audio
    /// tabs are shown: Apple iBoot (Apple
    /// Silicon) always; Apple UEFI (Intel without OpenCore, Clover or VirtualSMC)
    /// from the start, unless `isHackintosh` finds a Hackintosh-only audio driver
    /// once data has loaded; OpenCore with OCLP when `isHackintosh` says it is a
    /// Mac. False while OpenCore + OCLP is not settled yet (before data has
    /// loaded), so the tab never appears and then disappears on a Hackintosh.
    var isRealMac: Bool {
        let bootloader =
            (isDataLoaded
                ? HCBootloader.shared.getBootloader()
                : overviewData?.bootloader ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if bootloader.hasPrefix("apple iboot") { return true }
        if bootloader.hasPrefix("apple uefi") { return !isDataLoaded || !isHackintosh }
        if bootloader.hasPrefix("clover") { return false }
        if bootloader.hasPrefix("opencore") {
            guard FileManager.default.fileExists(atPath: InitGlobVar.oclpXmlFilePath),
                isDataLoaded
            else { return false }
            return !isHackintosh
        }
        return false
    }

    /// True when the sidebar and the Window menu show the Temperatures tab: real
    /// Macs, and Hackintoshes, where it is called Sensors. False while OpenCore +
    /// OCLP is not settled yet, so the tab does not change its name and content.
    var isTemperaturesTabVisible: Bool { isRealMac || isHackintoshEarly }

    /// True when the sidebar and the Window menu show an Audio tab: the Hackintosh
    /// one (`shouldShowAudioTab`, `AudioView`) or that of real Macs (`MacAudioView`).
    var isAudioTabVisible: Bool { shouldShowAudioTab || isRealMac }

    /// True when the Hackintosh audio tab (codec, driver, layout ID...) should be visible.
    /// Shown on Hackintoshes running AppleALC, SimpleHDA, HDAUniversal, IOAudioHDA, VoodooHDA (with getdump available),
    /// or with a USB, eqMac, HDMI, or DisplayPort audio device set as the default output.
    /// Hidden on real Macs and on Hackintoshes where none of these are active
    /// (or when VoodooHDA is active but getdump is not installed).
    /// Provisionally shown for OpenCore/Clover using the Overview snapshot while
    /// background detection finishes; no collectors are accessed before they are ready.
    var shouldShowAudioTab: Bool {
        if HCAudio.fakeAudioForScreenshots { return true }  // TEMPORARY (screenshots)
        guard isDataLoaded else {
            let bootloader =
                overviewData?.bootloader
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                ?? ""
            return bootloader.hasPrefix("opencore")
                || bootloader.hasPrefix("clover")
        }
        guard isHackintosh else { return false }
        let driver = HCAudio.shared.getAudioInfo().driver
        return AppState.hackintoshAudioDrivers.contains(driver)
    }

    private let defaults = UserDefaults.standard
    private let windowFrameKey = "MainWindowFrame"
    private var didStartLoading = false
    private init() {}

    @MainActor
    func startLoading() {
        guard !didStartLoading else { return }
        didStartLoading = true
        let displaySummary = OverviewSnapshot.screenSummary()
        // The Network, Bluetooth, Thunderbolt and USB tabs do not depend on the data files: collect them in parallel.
        HCNetwork.shared.prewarmInBackground()
        HCBluetooth.shared.prewarmInBackground()
        ThunderboltStore.shared.prewarmInBackground()
        HCUSB.shared.prewarmInBackground()
        DispatchQueue.global(qos: .userInitiated).async {
            // Fast path, as upstream commit 064d609: Graphics and Display come from native
            // APIs and Memory only needs the quick SPMemoryDataType report, so the Overview
            // appears almost instantly with its final values (no preliminary values flash).
            let nativeGPU = DispatchGroup()
            DispatchQueue.global(qos: .userInitiated).async(group: nativeGPU) {
                _ = HCGPU.shared.getNativeGPU()
            }
            CreateDataFiles.createOverviewDataFiles()
            nativeGPU.wait()
            let initial = OverviewSnapshot.initial(
                displaySummary: displaySummary
            )
            let showInitial = HCGPU.shared.getNativeGPU() != nil
            if showInitial {
                DispatchQueue.main.async {
                    AppState.shared.overviewData = initial
                }
            }

            // Slow reports, tooltips, detail tabs and audio detection continue on this
            // worker. Overview rows keep their values; only tooltips are filled in.
            // GPUs absent from Metal or with blank/Unknown names need SPDisplaysDataType;
            // Overview waits for the detailed snapshot instead of showing a placeholder.
            CreateDataFiles.getInitDataFiles()
            HardwareCollector.shared.getAllData()
            let detailed = OverviewSnapshot.detailed(from: initial)
            DispatchQueue.main.async {
                AppState.shared.overviewData = detailed
                AppState.shared.isDataLoaded = true
            }
        }
    }

    // MARK: - Window Frame Persistence

    func savedWindowFrame(for size: NSSize) -> NSRect? {
        guard let saved = defaults.string(forKey: windowFrameKey) else {
            return nil
        }
        var frame = NSRectFromString(saved)
        frame.size = size
        return frame
    }

    func saveWindowFrame(_ frame: NSRect) {
        defaults.set(NSStringFromRect(frame), forKey: windowFrameKey)
    }
}
