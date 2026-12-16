//
//  HCBluetooth.swift
//  About This Hack
//
//  Collects information about the Bluetooth controller from
//  `system_profiler SPBluetoothDataType` (controller_properties), plus the
//  community kexts used on Hackintoshes with Intel Bluetooth cards
//  (IntelBluetoothFirmware, IntelBTUnified), read from the loaded kext list.
//  For a USB controller, also the name of the XHC root port it hangs from
//  (e.g. HS07), read from the IORegistry.
//

import AppKit
import Foundation
import IOKit
import IOKit.kext

// MARK: - Bluetooth Info Model

struct BluetoothInfo: Sendable, Equatable {
    var isOn: Bool?
    var chipset = ""
    var firmware = ""
    var transport = ""
    var vendor = ""
    var services = ""
    var driver = ""
    var macAddress = ""
    /// Name of the XHC root port of a USB controller (e.g. "HS07"), else "".
    /// The Bluetooth tab shows it on Hackintoshes only.
    var usbPort = ""

    var hasData: Bool { !chipset.isEmpty || !macAddress.isEmpty }
}

// MARK: - HCBluetooth Collector

final class HCBluetooth: @unchecked Sendable {
    static let shared = HCBluetooth()

    /// Community kexts for Intel Bluetooth cards, shown as the driver when loaded.
    static let intelKexts = ["IntelBluetoothFirmware", "IntelBTUnified"]

    private let condition = NSCondition()
    private var cached: BluetoothInfo?
    private var isComputing = false

    private init() {}

    /// Cached info, or nil while the first collection is still running. Never blocks:
    /// safe on the main thread.
    func cachedBluetoothInfo() -> BluetoothInfo? {
        condition.lock()
        defer { condition.unlock() }
        return cached
    }

    /// Cached info. The first call computes it; never call it first from the main thread.
    func getBluetoothInfo() -> BluetoothInfo {
        cachedBluetoothInfo() ?? refresh()
    }

    /// Starts the first collection on a background thread (called at app launch,
    /// in parallel with the data files, so the Bluetooth tab is ready when selected).
    func prewarmInBackground() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.getBluetoothInfo()
        }
    }

    /// Recomputes the info (runs a shell command: background threads only). When a
    /// collection is already running, waits for it and returns its result instead
    /// of starting a second one.
    @discardableResult
    func refresh() -> BluetoothInfo {
        condition.lock()
        if isComputing {
            while isComputing { condition.wait() }
            let value = cached ?? BluetoothInfo()
            condition.unlock()
            return value
        }
        isComputing = true
        condition.unlock()

        var info = Self.parse(
            profilerJSON: run(
                "system_profiler SPBluetoothDataType -json 2>/dev/null"
            ),
            loadedKexts: Self.loadedKexts()
        )
        if info.transport.caseInsensitiveCompare("USB") == .orderedSame {
            info.usbPort = Self.xhciRootPortName()
        }

        condition.lock()
        cached = info
        isComputing = false
        condition.broadcast()
        condition.unlock()
        return info
    }

    // MARK: - Parsing

    /// Builds the info from `system_profiler SPBluetoothDataType -json` output and the
    /// loaded kexts (bundle identifier → version).
    static func parse(profilerJSON: String, loadedKexts: [String: String])
        -> BluetoothInfo
    {
        var info = BluetoothInfo()
        info.driver = intelDriver(in: loadedKexts)

        guard let data = profilerJSON.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
            let entries = json["SPBluetoothDataType"] as? [[String: Any]],
            let controller = entries.lazy.compactMap({
                $0["controller_properties"] as? [String: Any]
            }).first
        else { return info }

        func value(_ key: String) -> String {
            (controller[key] as? String ?? "").trimmingCharacters(
                in: .whitespaces
            )
        }

        switch value("controller_state") {
        case "attrib_on": info.isOn = true
        case "attrib_off": info.isOn = false
        default: break
        }
        info.chipset = value("controller_chipset")
        info.firmware = value("controller_firmwareVersion")
        info.transport = value("controller_transport")
        info.vendor = value("controller_vendorID")
        info.macAddress = value("controller_address")

        // "0x392039 < HFP AVRCP A2DP HID … >" → "HFP AVRCP A2DP HID …"
        let services = value("controller_supportedServices")
        if let open = services.firstIndex(of: "<"),
            let close = services.lastIndex(of: ">"), open < close
        {
            info.services = services[services.index(after: open)..<close]
                .split(separator: " ").joined(separator: ", ")
        }
        return info
    }

    /// "IntelBluetoothFirmware 2.4.0" when one of the Intel kexts is loaded, else "".
    static func intelDriver(in loadedKexts: [String: String]) -> String {
        intelKexts.compactMap { name in
            guard
                let (_, version) = loadedKexts.first(where: {
                    $0.key.localizedCaseInsensitiveContains(name)
                })
            else { return nil }
            return version.isEmpty ? name : "\(name) \(version)"
        }
        .joined(separator: ", ")
    }

    /// Bundle identifier → CFBundleVersion of every loaded kext (includes kexts
    /// injected by OpenCore or Clover).
    private static func loadedKexts() -> [String: String] {
        let keys = ["CFBundleIdentifier", "CFBundleVersion"] as CFArray
        guard
            let info = KextManagerCopyLoadedKextInfo(nil, keys)?
                .takeRetainedValue() as? [String: Any]
        else {
            return [:]
        }
        return info.reduce(into: [:]) { result, entry in
            result[entry.key] =
                (entry.value as? [String: Any])?["CFBundleVersion"] as? String
                ?? ""
        }
    }

    // MARK: - USB Port

    /// Name of the XHC root port (e.g. "HS07") the Bluetooth USB device hangs from,
    /// through any hubs in between (internal Bluetooth often sits behind one or two
    /// hubs, as BRCM20702 Hub). "" when there is no Bluetooth USB device or it is not
    /// on an XHCI controller.
    private static func xhciRootPortName() -> String {
        // Bluetooth HCI interface: Wireless Controller (0xE0), RF (1), Bluetooth (1).
        guard
            let matching = IOServiceMatching("IOUSBHostInterface")
                as NSMutableDictionary?
        else { return "" }
        matching["IOPropertyMatch"] = [
            "bInterfaceClass": 0xE0, "bInterfaceSubClass": 1,
            "bInterfaceProtocol": 1,
        ]
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                matching,
                &iterator
            ) == KERN_SUCCESS
        else {
            return ""
        }
        defer { IOObjectRelease(iterator) }

        while case let interface = IOIteratorNext(iterator), interface != 0 {
            defer { IOObjectRelease(interface) }
            if let name = rootPortName(above: interface) {
                return name
            }
        }
        return ""
    }

    /// Walks up the IOService plane from `entry` to the port whose parent is an XHCI
    /// controller (AppleUSBXHCI and its subclasses, e.g. AppleIntelCNLUSBXHCI) and
    /// returns that port's name.
    private static func rootPortName(above entry: io_registry_entry_t)
        -> String?
    {
        var current = entry
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        while true {
            var parent: io_registry_entry_t = 0
            guard
                IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
                    == KERN_SUCCESS
            else {
                return nil
            }
            if IOObjectConformsTo(parent, "AppleUSBXHCI") != 0 {
                IOObjectRelease(parent)
                guard IOObjectConformsTo(current, "AppleUSBHostPort") != 0
                else { return nil }
                var buffer = [CChar](
                    repeating: 0,
                    count: MemoryLayout<io_name_t>.size
                )
                guard IORegistryEntryGetName(current, &buffer) == KERN_SUCCESS
                else { return nil }
                let name = String(
                    decoding: buffer.prefix { $0 != 0 }.map {
                        UInt8(bitPattern: $0)
                    },
                    as: UTF8.self
                )
                return name.isEmpty ? nil : name
            }
            IOObjectRelease(current)
            current = parent
        }
    }
}

// MARK: - Bluetooth Controls
//
// Power switch, bluetoothd restart and Bluetooth Settings shortcut.
// Based on iTGower/AboutThisMac (commit 2431155).

enum BluetoothControls {

    /// Looks up a private IOBluetooth function.
    nonisolated private static func ioBluetoothSymbol(_ name: String)
        -> UnsafeMutableRawPointer?
    {
        guard
            let handle = dlopen(
                "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth",
                RTLD_NOW
            )
        else { return nil }
        return dlsym(handle, name)
    }

    /// Turns the Bluetooth controller on or off with the private IOBluetooth
    /// call that blueutil also uses. Returns false when it is not available.
    nonisolated static func setPower(_ on: Bool) -> Bool {
        guard
            let symbol = ioBluetoothSymbol(
                "IOBluetoothPreferenceSetControllerPowerState"
            )
        else { return false }
        typealias SetPowerFunction = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetPowerFunction.self)(on ? 1 : 0)
        return true
    }

    /// Current power state, read from IOBluetooth (faster than system_profiler).
    nonisolated static func powerState() -> Bool? {
        guard
            let symbol = ioBluetoothSymbol(
                "IOBluetoothPreferenceGetControllerPowerState"
            )
        else { return nil }
        typealias GetPowerFunction = @convention(c) () -> Int32
        return unsafeBitCast(symbol, to: GetPowerFunction.self)() != 0
    }

    /// Kills bluetoothd (launchd starts it again at once). Asks for an
    /// administrator password; returns false if the user cancels.
    nonisolated static func restartDaemon() -> Bool {
        let script = "do shell script \"/usr/bin/killall bluetoothd\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    @MainActor static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}
