//
//  HCBluetooth.swift
//  About This Hack
//
//  Collects information about the Bluetooth controller from
//  `system_profiler SPBluetoothDataType` (controller_properties), plus the
//  community kexts used on Hackintoshes with Intel Bluetooth cards
//  (IntelBluetoothFirmware, IntelBTUnified), read from the loaded kext list.
//  For a USB controller, also the name of the XHC root port it hangs from
//  (e.g. HS07), read from the IORegistry. The connected devices come from the
//  same report (device_connected); battery levels missing there (some Magic Mouse
//  units) come from the IORegistry.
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
    /// Manufacturer name, "" when neither the report nor the tables know it.
    var vendor = ""
    /// "004C:4A42", or "004C" when no product ID is reported.
    var idString = ""
    var services: [String] = []
    var driver = ""
    var macAddress = ""
    /// Name of the XHC root port of a USB controller (e.g. "HS07"), else "".
    /// The Bluetooth tab shows it on Hackintoshes only.
    var usbPort = ""

    /// Devices connected right now, sorted by name.
    var devices: [BluetoothDevice] = []

    var hasData: Bool { !chipset.isEmpty || !macAddress.isEmpty }
}

// MARK: - Bluetooth Device Model

struct BluetoothDevice: Sendable, Equatable, Identifiable {
    /// MAC address, or the name when none is reported.
    var id: String
    var name = ""
    var kind: BluetoothDeviceKind = .other
    var macAddress = ""
    /// Vendor and product IDs as reported ("0x004C"), "" when unknown.
    var vendorID = ""
    var productID = ""
    var firmware = ""
    var services: [String] = []
    /// Battery levels in percent, nil when not reported. Earphones report the
    /// left, right and case ones instead of the main one.
    var batteryMain: Int?
    var batteryLeft: Int?
    var batteryRight: Int?
    var batteryCase: Int?

    /// Manufacturer name, "" when the ID is not a known one.
    var vendor: String {
        guard let id = Int(vendorID.dropFirst(2), radix: 16) else { return "" }
        return BluetoothVendors.name(for: id) ?? ""
    }

    /// "004C:2014"
    var idString: String {
        guard vendorID.hasPrefix("0x"), productID.hasPrefix("0x") else { return "" }
        return "\(vendorID.dropFirst(2)):\(productID.dropFirst(2))"
    }

    /// Level shown on the card: the main battery, or the lowest earphone.
    var batteryLevel: Int? {
        batteryMain ?? [batteryLeft, batteryRight].compactMap { $0 }.min()
    }

    /// true when no battery level at all is known.
    var lacksBattery: Bool {
        batteryLevel == nil && batteryCase == nil
    }
}

/// What the device is, from the minor type macOS reports.
enum BluetoothDeviceKind: String, Sendable {
    case keyboard, mouse, trackpad, headphones, speaker, gameController, phone,
        tablet, computer, watch, other

    init(minorType: String, name: String) {
        // Some devices report no type: the name often tells.
        let type = minorType.isEmpty ? name : minorType
        func has(_ words: String...) -> Bool {
            words.contains { type.localizedCaseInsensitiveContains($0) }
        }
        if has("trackpad") {
            self = .trackpad
        } else if has("keyboard") {
            self = .keyboard
        } else if has("mouse") {
            self = .mouse
        } else if has("headphone", "headset", "earbuds", "airpods", "hands") {
            self = .headphones
        } else if has("speaker") {
            self = .speaker
        } else if has("gamepad", "joystick", "controller") {
            self = .gameController
        } else if has("phone") {
            self = .phone
        } else if has("ipad", "tablet") {
            self = .tablet
        } else if has("watch") {
            self = .watch
        } else if has("macbook", "imac", "laptop", "desktop", "computer") {
            self = .computer
        } else {
            self = .other
        }
    }

    /// nil: no fitting SF Symbol, the Bluetooth rune is shown.
    var systemImage: String? {
        switch self {
        case .keyboard: "keyboard"
        case .mouse: "computermouse"
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .headphones: "headphones"
        case .speaker: "hifispeaker"
        case .gameController: "gamecontroller"
        case .phone: "iphone"
        case .tablet: "ipad"
        case .computer: "laptopcomputer"
        case .watch: "applewatch"
        case .other: nil
        }
    }

    var localizedName: String {
        NSLocalizedString(
            "bluetooth.kind.\(rawValue)",
            comment: "Kind of Bluetooth device"
        )
    }
}

/// Vendor names. A device reports either a Bluetooth SIG company ID (Apple is
/// 0x004C) or a USB vendor ID (Microsoft is 0x045E).
enum BluetoothVendors {
    private static let sigNames: [Int: String] = [
        0x0002: "Intel", 0x0006: "Microsoft", 0x000A: "Qualcomm",
        0x000D: "Texas Instruments", 0x000F: "Broadcom", 0x001D: "Qualcomm",
        0x0046: "MediaTek", 0x004C: "Apple", 0x0055: "Plantronics",
        0x0057: "Harman", 0x0059: "Nordic Semiconductor", 0x005D: "Realtek",
        0x0067: "Jabra", 0x006B: "Polar", 0x0075: "Samsung", 0x0087: "Garmin",
        0x009E: "Bose", 0x00E0: "Google", 0x0103: "Bang & Olufsen",
        0x0111: "SteelSeries", 0x012D: "Sony", 0x0171: "Amazon",
        0x01DA: "Logitech", 0x027D: "Huawei", 0x038F: "Xiaomi",
        0x0494: "Sennheiser", 0x0553: "Nintendo", 0x055D: "Valve",
        0x065A: "Marshall", 0x068E: "Razer", 0x072F: "OnePlus", 0x079A: "OPPO",
        0x0CC2: "Anker", 0x0CCB: "Nothing",
    ]

    static func name(for id: Int) -> String? {
        sigNames[id] ?? USBVendors.name(for: id)
    }
}

/// What each service of the report is for, shown as its tooltip.
enum BluetoothServices {
    /// "" for a service that has no explanation.
    static func explanation(of service: String) -> String {
        let key = "bluetooth.service.\(service.lowercased())"
        let text = NSLocalizedString(key, comment: "What a Bluetooth service is for")
        return text == key ? "" : text
    }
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
        if info.devices.contains(where: \.lacksBattery) {
            info.devices = Self.fillingBatteries(
                of: info.devices,
                from: Self.registryBatteryLevels()
            )
        }
        #if DEBUG
        if BluetoothDemo.isEnabled { BluetoothDemo.addDevices(to: &info) }
        #endif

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
            let entries = json["SPBluetoothDataType"] as? [[String: Any]]
        else { return info }
        info.devices = connectedDevices(in: entries)

        guard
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
        let vendor = vendor(from: value("controller_vendorID"))
        info.vendor = vendor.name
        info.idString = [vendor.id, hexDigits(value("controller_productID"))]
            .filter { !$0.isEmpty }.joined(separator: ":")
        info.macAddress = value("controller_address")

        info.services = serviceList(value("controller_supportedServices"))
        return info
    }

    /// "0x004C (Apple)" → ("004C", "Apple"). Without a name in the report, the one
    /// of the tables.
    private static func vendor(from text: String) -> (id: String, name: String) {
        let parts = text.split(separator: " ", maxSplits: 1)
        let id = hexDigits(parts.first.map(String.init) ?? "")
        let reported = parts.dropFirst().first?
            .trimmingCharacters(in: CharacterSet(charactersIn: "() ")) ?? ""
        guard reported.isEmpty else { return (id, reported) }
        return (id, Int(id, radix: 16).flatMap(BluetoothVendors.name) ?? "")
    }

    /// "0x4A42" → "4A42", "" when it is not a hexadecimal number.
    private static func hexDigits(_ text: String) -> String {
        text.hasPrefix("0x") ? String(text.dropFirst(2)) : ""
    }

    /// "0x392039 < HFP AVRCP A2DP HID … >" → ["HFP", "AVRCP", "A2DP", "HID", …]
    private static func serviceList(_ services: String) -> [String] {
        guard let open = services.firstIndex(of: "<"),
            let close = services.lastIndex(of: ">"), open < close
        else { return [] }
        return services[services.index(after: open)..<close]
            .split(separator: " ").map(String.init)
    }

    /// `device_connected` is a list of one-entry dictionaries, name → properties.
    private static func connectedDevices(in entries: [[String: Any]])
        -> [BluetoothDevice]
    {
        entries
            .flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
            .flatMap { $0 }
            .map { name, value in
                device(name: name, properties: value as? [String: Any] ?? [:])
            }
            // The order of the report is not stable.
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    private static func device(name: String, properties: [String: Any])
        -> BluetoothDevice
    {
        func value(_ key: String) -> String {
            (properties[key] as? String ?? "").trimmingCharacters(
                in: .whitespaces
            )
        }
        // "85%", or "85 %" depending on the locale.
        func battery(_ part: String) -> Int? {
            Int(value("device_batteryLevel\(part)").filter(\.isNumber))
        }
        let address = value("device_address")
        return BluetoothDevice(
            id: address.isEmpty ? name : address,
            name: name,
            kind: BluetoothDeviceKind(
                minorType: value("device_minorType"),
                name: name
            ),
            macAddress: address,
            vendorID: value("device_vendorID"),
            productID: value("device_productID"),
            firmware: value("device_firmwareVersion"),
            services: serviceList(value("device_services")),
            batteryMain: battery("Main"),
            batteryLeft: battery("Left"),
            batteryRight: battery("Right"),
            batteryCase: battery("Case")
        )
    }

    // MARK: - Battery Fallback

    /// Sets the main battery of the devices that have no level, from `levels`
    /// (keys as returned by `addressKey`).
    static func fillingBatteries(
        of devices: [BluetoothDevice],
        from levels: [String: Int]
    ) -> [BluetoothDevice] {
        devices.map { device in
            guard device.lacksBattery, !device.macAddress.isEmpty else {
                return device
            }
            var device = device
            device.batteryMain = levels[addressKey(device.macAddress)]
            return device
        }
    }

    /// "AC:BC:32:00:00:01" and "ac-bc-32-00-00-01" → "acbc32000001"
    private static func addressKey(_ address: String) -> String {
        address.lowercased().filter(\.isHexDigit)
    }

    /// Battery levels published in the IORegistry by the drivers of the connected
    /// HID devices, by address. system_profiler leaves some of them out (seen with
    /// a Magic Mouse 2), though the Bluetooth menu of macOS shows them.
    private static func registryBatteryLevels() -> [String: Int] {
        guard
            let matching = IOServiceMatching("IOService")
                as NSMutableDictionary?
        else { return [:] }
        matching["IOPropertyExistsMatch"] = "BatteryPercent"
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                matching,
                &iterator
            ) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iterator) }

        var levels: [String: Int] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(
                    service,
                    key as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeRetainedValue()
            }
            // 0 is what a driver holds before the device has reported its level.
            guard let level = property("BatteryPercent") as? Int,
                (1...100).contains(level),
                let address = property("DeviceAddress") as? String
            else { continue }
            levels[addressKey(address)] = level
        }
        return levels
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

// MARK: - Demo Data

#if DEBUG
/// Fake devices to try the Bluetooth tab without any: launch a Debug build with
/// `-ATHDemoBluetooth YES`. The game controller connects and disconnects every
/// 10 seconds, to see the list follow the changes. They go away when Bluetooth
/// is turned off, as real ones do.
enum BluetoothDemo {
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "ATHDemoBluetooth")
    }

    static func addDevices(to info: inout BluetoothInfo) {
        guard info.isOn != false else { return }
        info.devices += [headphones, keyboard]
        if Int(ProcessInfo.processInfo.systemUptime / 10).isMultiple(of: 2) {
            info.devices.append(gameController)
        }
        info.devices.sort { $0.name.lowercased() < $1.name.lowercased() }
    }

    private static let headphones = BluetoothDevice(
        id: "bt-demo-headphones", name: "AirPods Pro", kind: .headphones,
        macAddress: "02:00:00:AA:BB:01", vendorID: "0x004C", productID: "0x2014",
        firmware: "7A305", services: ["HFP", "AVRCP", "A2DP", "AACP", "GATT"],
        batteryLeft: 85, batteryRight: 80, batteryCase: 60
    )
    private static let keyboard = BluetoothDevice(
        id: "bt-demo-keyboard", name: "Magic Keyboard", kind: .keyboard,
        macAddress: "02:00:00:AA:BB:02", vendorID: "0x004C", productID: "0x029C",
        firmware: "2.0.6", services: ["HID", "ACL"], batteryMain: 45
    )
    private static let gameController = BluetoothDevice(
        id: "bt-demo-controller", name: "DualSense Wireless Controller",
        kind: .gameController, macAddress: "02:00:00:AA:BB:03",
        vendorID: "0x054C", productID: "0x0CE6", firmware: "1.0.0",
        services: ["HID"], batteryMain: 15
    )
}
#endif
