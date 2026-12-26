//
//  HCUSB.swift
//  About This Hack
//
//  Collects the USB devices connected to the Mac from the IORegistry (no shell
//  command, so it is fast and the same on every macOS release): every
//  IOUSBHostDevice that is not a hub, with the controller root port it hangs from
//  (named as in the ACPI tables, e.g. HS07, instead of its location ID), the hub
//  in between if any, the connector type of that port, how it is attached
//  (built-in, removable, non-removable), link speed, USB version, power and IDs.
//

import Foundation
import IOKit

// MARK: - USB Device Model

struct USBDevice: Sendable, Equatable, Identifiable {
    /// Location ID as hex ("0x14500000"): unique while the device is connected.
    var id: String
    var locationID: UInt32 = 0
    var name = ""
    var vendor = ""
    var vendorID = 0
    var productID = 0
    var kind: USBDeviceKind = .other
    /// Root port of the controller, without the location ("HS05", "SS01"), or the
    /// physical receptacle on Apple Silicon ("USB-C port 2").
    var port = ""
    /// Registry name of the controller ("XHC", "XHC2"…).
    var controller = ""
    /// Name of the hub the device is plugged into, "" when on a root port.
    var hub = ""
    /// `UsbConnector` of the root port (ACPI _UPC type), nil when not reported.
    var connector: Int?
    /// `USBPortType`: 0 removable, 1 non-removable (captive), 2 built-in.
    var portType: Int?
    /// Link speed in bits per second.
    var linkSpeed: Int64 = 0
    /// `Device Speed`: 0 low, 1 full, 2 high, 3 super, 4 super+, 5 super+ x2.
    var speedIndex: Int?
    /// bcdUSB, e.g. 0x0200 or 0x0320.
    var bcdUSB = 0
    /// Power allocated to the device in mA, 0 when not reported.
    var powerMilliamps = 0

    /// "05AC:026C"
    var idString: String {
        String(format: "%04X:%04X", vendorID, productID)
    }
}

/// What the device is, guessed from its device and interface classes.
enum USBDeviceKind: String, Sendable {
    case keyboard, mouse, gameController, hid, storage, audio, video, bluetooth,
        wireless, printer, network, smartCard, billboard, vendorSpecific, other

    var systemImage: String {
        switch self {
        case .keyboard: "keyboard"
        case .mouse: "computermouse"
        case .gameController: "gamecontroller"
        case .hid: "hand.point.up.left"
        case .storage: "externaldrive"
        case .audio: "hifispeaker"
        case .video: "web.camera"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .wireless: "wifi"
        case .printer: "printer"
        case .network: "network"
        case .smartCard: "creditcard"
        case .billboard: "rectangle.connected.to.line.below"
        case .vendorSpecific, .other: "cable.connector"
        }
    }

    var localizedName: String {
        NSLocalizedString("usb.kind.\(rawValue)", comment: "Kind of USB device")
    }
}

// MARK: - HCUSB Collector

final class HCUSB: @unchecked Sendable {
    static let shared = HCUSB()

    private let lock = NSLock()
    private var cached: [USBDevice]?

    private init() {}

    /// Cached devices, or nil before the first collection. Never blocks.
    func cachedDevices() -> [USBDevice]? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    /// Starts the first collection on a background thread at app launch.
    func prewarmInBackground() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.refresh()
        }
    }

    /// Reads the devices again from the IORegistry. Background threads only.
    @discardableResult
    func refresh() -> [USBDevice] {
        let devices = Self.collect()
        lock.lock()
        cached = devices
        lock.unlock()
        return devices
    }

    // MARK: - Collection

    private static func collect() -> [USBDevice] {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching("IOUSBHostDevice"),
                &iterator
            ) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var devices: [USBDevice] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let device = device(from: entry) {
                devices.append(device)
            }
        }
        // Controller, then port order within it.
        return devices.sorted { $0.locationID < $1.locationID }
    }

    private static func device(from entry: io_registry_entry_t) -> USBDevice? {
        let interfaces = interfaceClasses(of: entry)
        let deviceClass = intProperty(entry, "bDeviceClass") ?? 0
        // Hubs (device class 9, or a hub interface) are left out.
        if deviceClass == 9 || interfaces.contains(where: { $0.class == 9 }) {
            return nil
        }

        let locationID = UInt32(
            truncatingIfNeeded: intProperty(entry, "locationID") ?? 0
        )
        var device = USBDevice(id: String(format: "0x%08x", locationID))
        device.locationID = locationID
        device.vendorID = intProperty(entry, "idVendor") ?? 0
        device.productID = intProperty(entry, "idProduct") ?? 0
        device.name =
            stringProperty(entry, "USB Product Name")
            ?? stringProperty(entry, "kUSBProductString")
            ?? registryName(entry)
        if device.name.isEmpty {
            device.name = NSLocalizedString(
                "usb.unknown_device",
                comment: "Name of a USB device that reports none"
            )
        }
        device.vendor =
            stringProperty(entry, "USB Vendor Name")
            ?? stringProperty(entry, "kUSBVendorString")
            ?? USBVendors.name(for: device.vendorID)
            ?? ""
        device.kind = kind(deviceClass: deviceClass, interfaces: interfaces)
        device.portType = intProperty(entry, "USBPortType")
        device.speedIndex = intProperty(entry, "Device Speed")
        if let speed = int64Property(entry, "UsbLinkSpeed") {
            device.linkSpeed = speed
        }
        device.bcdUSB = intProperty(entry, "bcdUSB") ?? 0
        device.powerMilliamps = intProperty(entry, "UsbPowerSinkAllocation") ?? 0

        let path = PortPath(above: entry)
        device.port = path.rootPort
        device.controller = path.controller
        device.hub = path.hub
        device.connector = path.connector
        return device
    }

    /// The device kind from the device class, or from the most telling interface.
    private static func kind(
        deviceClass: Int,
        interfaces: [(class: Int, subClass: Int, protocol: Int)]
    ) -> USBDeviceKind {
        let classes = interfaces.map(\.class) + [deviceClass]
        func has(_ c: Int) -> Bool { classes.contains(c) }

        if interfaces.contains(where: { $0.class == 0xE0 && $0.subClass == 1 && $0.protocol == 1 })
            || (deviceClass == 0xE0 && interfaces.isEmpty)
        {
            return .bluetooth
        }
        if interfaces.contains(where: { $0.class == 3 && $0.protocol == 1 }) {
            return .keyboard
        }
        if interfaces.contains(where: { $0.class == 3 && $0.protocol == 2 }) {
            return .mouse
        }
        if has(0x0E) { return .video }
        if has(8) { return .storage }
        if has(1) { return .audio }
        if has(7) { return .printer }
        if has(2) || has(0x0A) { return .network }
        if has(0x0B) { return .smartCard }
        if has(0x58) || interfaces.contains(where: { $0.class == 0xFF && $0.subClass == 0x5D }) {
            return .gameController  // Xbox controllers
        }
        if has(3) { return .hid }
        if has(0xE0) { return .wireless }
        if has(0x11) { return .billboard }
        if has(0xFF) { return .vendorSpecific }
        return .other
    }

    /// Class, subclass and protocol of the device's interfaces (its IOUSBHostInterface
    /// children in the IOService plane).
    private static func interfaceClasses(of entry: io_registry_entry_t)
        -> [(class: Int, subClass: Int, protocol: Int)]
    {
        var iterator: io_iterator_t = 0
        guard
            IORegistryEntryCreateIterator(
                entry,
                kIOServicePlane,
                IOOptionBits(kIORegistryIterateRecursively),
                &iterator
            ) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var result: [(class: Int, subClass: Int, protocol: Int)] = []
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            guard IOObjectConformsTo(child, "IOUSBHostInterface") != 0,
                let interfaceClass = intProperty(child, "bInterfaceClass")
            else { continue }
            result.append(
                (
                    interfaceClass,
                    intProperty(child, "bInterfaceSubClass") ?? 0,
                    intProperty(child, "bInterfaceProtocol") ?? 0
                )
            )
        }
        return result
    }

    // MARK: - Port Path

    /// Where a device hangs from: the root port of its controller and the hub
    /// in between, found by walking up the IOService plane.
    private struct PortPath {
        var rootPort = ""
        var controller = ""
        var hub = ""
        var connector: Int?

        init(above entry: io_registry_entry_t) {
            var current = entry
            IOObjectRetain(current)
            defer { IOObjectRelease(current) }

            while true {
                var parent: io_registry_entry_t = 0
                guard
                    IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
                        == KERN_SUCCESS
                else { return }

                // The nearest hub above the device (hubs are IOUSBHostDevices too).
                if hub.isEmpty, IOObjectConformsTo(parent, "IOUSBHostDevice") != 0 {
                    hub =
                        HCUSB.stringProperty(parent, "USB Product Name")
                        ?? HCUSB.registryName(parent)
                }
                // XHCI, and EHCI on older Macs.
                if IOObjectConformsTo(parent, "AppleUSBHostController") != 0 {
                    controller = HCUSB.registryName(parent)
                    if IOObjectConformsTo(current, "AppleUSBHostPort") != 0 {
                        rootPort = HCUSB.registryName(current)
                        connector = HCUSB.intProperty(current, "UsbConnector")
                        // Apple Silicon: "usb-drd1-port-hs" says little; its
                        // UsbIOPort names the physical receptacle ("Port-USB-C@2").
                        if let physical = PhysicalPort(of: current) {
                            rootPort = physical.name
                            controller = ""
                            if connector == nil, physical.type == "USB-C" {
                                connector = 9
                            }
                        }
                    }
                    IOObjectRelease(parent)
                    return
                }
                IOObjectRelease(current)
                current = parent
            }
        }
    }

    /// Physical receptacle of an Apple Silicon root port, from its `UsbIOPort`
    /// property: the HPM interface `Port-USB-C@2`, whose `PortTypeDescription`
    /// and `PortNumber` give "USB-C port 2". Nil on Intel Macs and Hackintoshes.
    private struct PhysicalPort {
        let type: String
        let number: Int
        var name: String {
            String(
                format: NSLocalizedString("usb.physical_port", comment: "USB-C port 2"),
                type, number
            )
        }

        init?(of port: io_registry_entry_t) {
            guard let path = HCUSB.stringProperty(port, "UsbIOPort") else { return nil }
            let hpm = IORegistryEntryFromPath(kIOMainPortDefault, path)
            defer { if hpm != 0 { IOObjectRelease(hpm) } }

            // Fallback on the path itself: ".../Port-USB-C@2".
            let last = path.split(separator: "/").last.map(String.init) ?? ""
            let parts = last.split(separator: "@")
            var type = parts.first.map { String($0) } ?? ""
            if type.hasPrefix("Port-") { type.removeFirst("Port-".count) }
            var number = parts.count > 1 ? Int(parts[1]) : nil

            if hpm != 0 {
                if let description = HCUSB.stringProperty(hpm, "PortTypeDescription") {
                    type = description
                }
                number = HCUSB.intProperty(hpm, "PortNumber") ?? number
            }
            guard !type.isEmpty, let number else { return nil }
            self.type = type
            self.number = number
        }
    }

    // MARK: - IORegistry Helpers

    fileprivate static func property(_ entry: io_registry_entry_t, _ key: String)
        -> Any?
    {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }

    fileprivate static func intProperty(_ entry: io_registry_entry_t, _ key: String)
        -> Int?
    {
        switch property(entry, key) {
        case let number as NSNumber: return number.intValue
        case let data as Data where !data.isEmpty:
            // Little-endian, as "port" = <0b000000>.
            return data.prefix(8).reversed().reduce(0) { $0 << 8 | Int($1) }
        default: return nil
        }
    }

    fileprivate static func int64Property(_ entry: io_registry_entry_t, _ key: String)
        -> Int64?
    {
        (property(entry, key) as? NSNumber)?.int64Value
    }

    fileprivate static func stringProperty(_ entry: io_registry_entry_t, _ key: String)
        -> String?
    {
        guard let value = property(entry, key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Registry name without the location ("HS07@14700000" is reported as "HS07").
    fileprivate static func registryName(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else {
            return ""
        }
        let name = String(
            decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self
        )
        return String(name.split(separator: "@").first ?? "")
    }
}

// MARK: - Formatting

extension USBDevice {
    /// "HS05 (XHC)", or just the port when the controller has no name.
    var portDescription: String {
        guard !port.isEmpty else { return "" }
        return controller.isEmpty ? port : "\(port) (\(controller))"
    }

    /// Built-in, Removable or Non-removable, as System Information.
    var attachment: String {
        switch portType {
        case 0: NSLocalizedString("usb.attachment.removable", comment: "USB device attachment")
        case 1: NSLocalizedString("usb.attachment.non_removable", comment: "USB device attachment")
        case 2: NSLocalizedString("usb.attachment.built_in", comment: "USB device attachment")
        default: ""
        }
    }

    /// Connector of the root port (only for a device plugged straight into it:
    /// behind a hub it says nothing about the device).
    var connectorName: String {
        guard hub.isEmpty, let connector else { return "" }
        switch connector {
        case 0, 3: return "USB-A"
        case 1: return "Mini-AB"
        case 4, 7: return "USB-B"
        case 5, 6: return "Micro-B"
        case 8, 9, 10: return "USB-C"
        case 255:
            return NSLocalizedString("usb.connector.internal", comment: "Internal USB connector")
        default: return ""
        }
    }

    /// "480 Mb/s (High Speed)"
    var speedDescription: String {
        let bits = linkSpeed > 0 ? linkSpeed : Self.nominalSpeed(speedIndex)
        guard bits > 0 else { return "" }
        let rate: String
        if bits >= 1_000_000_000 {
            rate = String(format: NSLocalizedString("usb.speed_gbps", comment: "Gb/s"),
                          Self.trimmed(Double(bits) / 1e9))
        } else {
            rate = String(format: NSLocalizedString("usb.speed_mbps", comment: "Mb/s"),
                          Self.trimmed(Double(bits) / 1e6))
        }
        let names = ["Low Speed", "Full Speed", "High Speed", "SuperSpeed",
                     "SuperSpeed+", "SuperSpeed+ 20 Gb/s"]
        if let speedIndex, names.indices.contains(speedIndex) {
            return "\(rate) (\(names[speedIndex]))"
        }
        return rate
    }

    /// "2.0", "3.2"…
    var usbVersion: String {
        guard bcdUSB > 0 else { return "" }
        let major = (bcdUSB >> 8) & 0xFF
        let minor = (bcdUSB >> 4) & 0x0F
        let sub = bcdUSB & 0x0F
        return sub > 0 ? "\(major).\(minor).\(sub)" : "\(major).\(minor)"
    }

    var powerDescription: String {
        powerMilliamps > 0 ? "\(powerMilliamps) mA" : ""
    }

    private static func nominalSpeed(_ index: Int?) -> Int64 {
        switch index {
        case 0: 1_500_000
        case 1: 12_000_000
        case 2: 480_000_000
        case 3: 5_000_000_000
        case 4: 10_000_000_000
        case 5: 20_000_000_000
        default: 0
        }
    }

    /// "1.5", "12", "480": no trailing zeros, decimal separator of the locale.
    private static func trimmed(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

// MARK: - Vendor Names

/// Names of common vendors, for devices that report no vendor string.
enum USBVendors {
    private static let names: [Int: String] = [
        0x03F0: "HP", 0x041E: "Creative", 0x045E: "Microsoft", 0x046D: "Logitech",
        0x04CA: "Lite-On", 0x04E8: "Samsung", 0x04F2: "Chicony", 0x0502: "Acer",
        0x054C: "Sony", 0x056A: "Wacom", 0x058F: "Alcor Micro", 0x05AC: "Apple",
        0x05E3: "Genesys Logic", 0x0781: "SanDisk", 0x07AB: "Freecom",
        0x08BB: "Texas Instruments", 0x0930: "Toshiba", 0x0951: "Kingston",
        0x0A12: "Cambridge Silicon Radio", 0x0A5C: "Broadcom", 0x0B05: "ASUS",
        0x0BC2: "Seagate", 0x0BDA: "Realtek", 0x0CF3: "Qualcomm Atheros",
        0x0D8C: "C-Media", 0x1058: "Western Digital", 0x1050: "Yubico",
        0x10C4: "Silicon Labs", 0x1235: "Focusrite", 0x1462: "MSI",
        0x152D: "JMicron", 0x1532: "Razer", 0x174C: "ASMedia", 0x17EF: "Lenovo",
        0x18D1: "Google", 0x1A40: "Terminus Technology", 0x1B1C: "Corsair",
        0x1D6B: "Linux Foundation", 0x2109: "VIA Labs", 0x2357: "TP-Link",
        0x248A: "Maxxter", 0x26CE: "ASRock", 0x2717: "Xiaomi", 0x8087: "Intel",
        0x0403: "FTDI", 0x067B: "Prolific", 0x0B95: "ASIX", 0x1A86: "QinHeng",
        0x0E8D: "MediaTek", 0x13D3: "AzureWave", 0x2C7C: "Quectel",
        0x047D: "Kensington", 0x047F: "Plantronics", 0x0489: "Foxconn",
        0x04B4: "Cypress", 0x050D: "Belkin", 0x056E: "Elecom", 0x057E: "Nintendo",
        0x05A7: "Bose", 0x05FC: "Harman", 0x0B0E: "Jabra", 0x0BB4: "HTC",
        0x0FD9: "Elgato", 0x1038: "SteelSeries", 0x12D1: "Huawei",
        0x1395: "Sennheiser", 0x2001: "D-Link", 0x22B8: "Motorola", 0x22D9: "OPPO",
        0x24AE: "Rapoo", 0x2833: "Oculus", 0x28DE: "Valve", 0x2A70: "OnePlus",
        0x2DC8: "8BitDo", 0x3434: "Keychron", 0x413C: "Dell", 0x7392: "Edimax",
        0x8086: "Intel",
    ]

    static func name(for vendorID: Int) -> String? {
        names[vendorID]
    }
}

// MARK: - USB Changes

/// Signals when a USB device is connected or disconnected, as an AsyncStream
/// (IOKit first-match and terminated notifications on IOUSBHostDevice).
enum USBChanges {
    private final class Observer: @unchecked Sendable {
        let continuation: AsyncStream<Void>.Continuation
        var port: IONotificationPortRef?
        var iterators: [io_iterator_t] = []

        init(_ continuation: AsyncStream<Void>.Continuation) {
            self.continuation = continuation
        }

        func stop() {
            iterators.forEach { IOObjectRelease($0) }
            iterators = []
            if let port { IONotificationPortDestroy(port) }
            port = nil
        }
    }

    /// Empties the iterator (required to re-arm the notification).
    private static func drain(_ iterator: io_iterator_t) {
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            IOObjectRelease(entry)
        }
    }

    static func stream() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observer = Observer(continuation)
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
                continuation.finish()
                return
            }
            let queue = DispatchQueue(label: "AboutThisHack.USBChanges")
            observer.port = port
            IONotificationPortSetDispatchQueue(port, queue)

            let context = Unmanaged.passUnretained(observer).toOpaque()
            let callback: IOServiceMatchingCallback = { info, iterator in
                USBChanges.drain(iterator)
                guard let info else { return }
                Unmanaged<Observer>.fromOpaque(info).takeUnretainedValue()
                    .continuation.yield()
            }
            for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                if IOServiceAddMatchingNotification(
                    port,
                    type,
                    IOServiceMatching("IOUSBHostDevice"),
                    callback,
                    context,
                    &iterator
                ) == KERN_SUCCESS {
                    // Arms the notification; the devices already there are not changes.
                    drain(iterator)
                    observer.iterators.append(iterator)
                }
            }
            continuation.onTermination = { _ in
                queue.async { observer.stop() }
            }
        }
    }
}
