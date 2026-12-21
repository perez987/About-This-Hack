//
//  HCNetwork.swift
//  About This Hack
//
//  Collects the network connections of the current location, as System Settings
//  lists them. Active ones (with an IPv4 address that is not self-assigned,
//  169.254.x.x) carry their details and come first: the primary interface (from
//  SystemConfiguration, the same source macOS uses for routing), then the others
//  in service order. Inactive ones only have a name and an interface. Details come from `system_profiler SPNetworkDataType`,
//  `SPEthernetDataType` (controller name), CoreWLAN (Wi-Fi; `SPAirPortDataType` only as
//  a fallback because it takes several seconds) and `ifconfig`.
//

import CoreWLAN
import Foundation
import IOKit
import SystemConfiguration

// MARK: - Network Info Model

enum NetworkKind: Sendable {
    case ethernet, wifi, iPhone, bluetooth, thunderbolt, other

    var systemImage: String {
        switch self {
        case .ethernet: "network"
        case .wifi: "wifi"
        case .iPhone: "iphone"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .thunderbolt: "bolt.horizontal"
        case .other: "network"
        }
    }
}

struct NetworkInfo: Sendable, Equatable, Identifiable {
    /// Connected: has an IPv4 address that is not self-assigned. Inactive
    /// connections have no details.
    var isActive = false
    /// The interface macOS routes traffic through.
    var isPrimary = false
    var kind: NetworkKind = .other
    var typeName = ""
    var serviceName = ""
    var bsdName = ""
    var ipv4 = ""
    var router = ""
    var dns = ""
    var configMethod = ""
    var ipv6 = ""
    var macAddress = ""
    var media = ""
    // Ethernet controller (SPEthernetDataType)
    var controller = ""
    var controllerIDs = ""
    var driver = ""
    // Wi-Fi (SPAirPortDataType)
    var ssid = ""
    var phyMode = ""
    var channel = ""
    var txRate = ""

    var id: String { bsdName + "/" + serviceName }
}

// MARK: - HCNetwork Collector

final class HCNetwork: @unchecked Sendable {
    static let shared = HCNetwork()

    /// Placeholder macOS returns instead of the current Wi-Fi MAC address.
    static let redactedMAC = "02:00:00:00:00:00"

    private let condition = NSCondition()
    private var cached: [NetworkInfo]?
    private var isComputing = false

    private init() {}

    /// Cached connections (primary first, inactive last), or nil while the first collection
    /// is still running. Never blocks: safe on the main thread.
    func cachedNetworkInfo() -> [NetworkInfo]? {
        condition.lock()
        defer { condition.unlock() }
        return cached
    }

    /// Cached connections. The first call computes them; never call it first
    /// from the main thread.
    func getNetworkInfo() -> [NetworkInfo] {
        cachedNetworkInfo() ?? refresh()
    }

    /// Starts the first collection on a background thread (called at app launch,
    /// in parallel with the data files, so the Network tab is ready when selected).
    func prewarmInBackground() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.getNetworkInfo()
        }
    }

    /// Recomputes the info (runs shell commands: background threads only). When a
    /// collection is already running, waits for it and returns its result instead
    /// of starting a second one.
    @discardableResult
    func refresh() -> [NetworkInfo] {
        condition.lock()
        if isComputing {
            while isComputing { condition.wait() }
            let value = cached ?? []
            condition.unlock()
            return value
        }
        isComputing = true
        condition.unlock()

        let info = compute()

        condition.lock()
        cached = info
        isComputing = false
        condition.broadcast()
        condition.unlock()
        return info
    }

    // MARK: - Compute

    private func compute() -> [NetworkInfo] {
        // System Settings and networksetup skip services macOS marks as hidden
        // (e.g. en3/en4 on Apple Silicon, the USB-C device-mode NCM interfaces
        // paired with anpi0/anpi1); system_profiler lists them, so drop them here.
        let hidden = Self.hiddenInterfaces()
        let services = jsonArray(
            run("system_profiler SPNetworkDataType -json 2>/dev/null"),
            key: "SPNetworkDataType"
        ).filter { !hidden.contains($0["interface"] as? String ?? "") }
        let primary = primaryInterface()

        // Active: an IPv4 address that is not self-assigned. One row per interface
        // (the first service in order when several share it).
        var seen = Set<String>()
        let sorted = services.sorted {
            Self.displayOrder($0, $1, primary: primary)
        }
        let active = sorted
            .filter { !Self.routableIPv4(ipv4Addresses($0)).isEmpty }
            .filter { seen.insert($0["interface"] as? String ?? UUID().uuidString).inserted }

        let inactive = sorted
            .filter { Self.routableIPv4(ipv4Addresses($0)).isEmpty }
            .map { service in
                var info = basicInfo(service)
                // Only to show itlwm as Wi-Fi.
                addRegistryController(to: &info)
                return info
            }

        // Read once for all the rows, only when a row needs them.
        var ethernetControllers: [[String: Any]]?
        return active.map { service in
            var info = details(service)
            info.isPrimary = info.bsdName == primary
            switch info.kind {
            case .ethernet:
                if ethernetControllers == nil {
                    ethernetControllers = jsonArray(
                        run("system_profiler SPEthernetDataType -json 2>/dev/null"),
                        key: "SPEthernetDataType"
                    )
                }
                addEthernetController(to: &info, controllers: ethernetControllers ?? [])
            case .wifi: addWiFiDetails(to: &info)
            default: break
            }
            addRegistryController(to: &info)
            return info
        } + inactive
    }

    /// Name, interface and kind: all there is to know about an inactive connection.
    private func basicInfo(_ service: [String: Any]) -> NetworkInfo {
        var info = NetworkInfo()
        info.serviceName = service["_name"] as? String ?? ""
        info.bsdName = service["interface"] as? String ?? ""
        let type = service["type"] as? String ?? ""
        let hardware = service["hardware"] as? String ?? ""
        info.kind = Self.kind(
            name: info.serviceName,
            type: type,
            hardware: hardware
        )
        info.typeName = Self.typeName(info.kind, fallback: type)
        return info
    }

    /// Fields read from the SPNetworkDataType service and from ifconfig.
    private func details(_ service: [String: Any]) -> NetworkInfo {
        var info = basicInfo(service)
        info.isActive = true

        let ipv4 = service["IPv4"] as? [String: Any] ?? [:]
        info.ipv4 = Self.routableIPv4(ipv4Addresses(service))
            .joined(separator: ", ")
        info.router = ipv4["Router"] as? String ?? ""
        info.configMethod = ipv4["ConfigMethod"] as? String ?? ""

        let ipv6 = service["IPv6"] as? [String: Any] ?? [:]
        info.ipv6 =
            (ipv6["Addresses"] as? [String])?.first {
                !$0.lowercased().hasPrefix("fe80")
            } ?? ""

        let dns = service["DNS"] as? [String: Any] ?? [:]
        info.dns = (dns["ServerAddresses"] as? [String] ?? []).joined(
            separator: ", "
        )

        // ifconfig: MAC address and negotiated media (e.g. "1000baseT <full-duplex>").
        if !info.bsdName.isEmpty {
            let ifconfig = run("ifconfig \(info.bsdName) 2>/dev/null")
            for line in ifconfig.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("ether ") {
                    info.macAddress = String(trimmed.dropFirst(6))
                        .trimmingCharacters(in: .whitespaces)
                } else if trimmed.hasPrefix("media:"),
                    let open = trimmed.firstIndex(of: "("),
                    let close = trimmed.lastIndex(of: ")"), open < close
                {
                    info.media = String(
                        trimmed[trimmed.index(after: open)..<close]
                    )
                }
            }
        }
        // Without Location Services permission macOS hides the current Wi-Fi address
        // from apps (ifconfig/getifaddrs return 02:00:00:00:00:00). system_profiler still
        // reports the hardware (factory) address: show that one instead.
        if info.macAddress.isEmpty || info.macAddress == Self.redactedMAC {
            let ethernet = service["Ethernet"] as? [String: Any] ?? [:]
            let hardware = ethernet["MAC Address"] as? String ?? ""
            let isUsable = !hardware.isEmpty && hardware != Self.redactedMAC
            info.macAddress = isUsable ? hardware : ""
        }

        return info
    }

    private func addRegistryController(to info: inout NetworkInfo) {
        // Fallback (and itlwm detection) from the IORegistry when system_profiler
        // does not list the controller (e.g. Hackintosh kexts such as itlwm).
        guard info.kind == .ethernet || info.kind == .wifi, info.driver.isEmpty,
            let registry = Self.registryController(bsdName: info.bsdName)
        else { return }
        info.driver = registry.driver
        if info.controller.isEmpty { info.controller = registry.model }
        if info.controllerIDs.isEmpty { info.controllerIDs = registry.ids }
        // itlwm drives Intel Wi-Fi cards but presents them to macOS as Ethernet.
        if registry.driver.lowercased() == "itlwm" {
            info.kind = .wifi
            info.typeName = Self.typeName(.wifi, fallback: info.typeName)
        }
    }

    /// Driver class, model and PCI IDs of the controller behind a BSD interface, read from the IORegistry.
    private static func registryController(bsdName: String) -> (
        driver: String, model: String, ids: String
    )? {
        guard !bsdName.isEmpty,
            let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName)
        else { return nil }
        let interface = IOServiceGetMatchingService(
            kIOMainPortDefault,
            matching
        )
        guard interface != 0 else { return nil }
        defer { IOObjectRelease(interface) }

        var controller: io_registry_entry_t = 0
        guard
            IORegistryEntryGetParentEntry(
                interface,
                kIOServicePlane,
                &controller
            ) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(controller) }

        var className = [CChar](repeating: 0, count: 128)
        IOObjectGetClass(controller, &className)
        let driver = String(
            decoding: className.prefix { $0 != 0 }.map {
                UInt8(bitPattern: $0)
            },
            as: UTF8.self
        )
        let model =
            IORegistryEntryCreateCFProperty(
                controller,
                "IOModel" as CFString,
                kCFAllocatorDefault,
                0
            )?
            .takeRetainedValue() as? String ?? ""

        var ids = ""
        var pci: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(controller, kIOServicePlane, &pci)
            == KERN_SUCCESS
        {
            defer { IOObjectRelease(pci) }
            func hexID(_ key: String) -> String? {
                guard
                    let data = IORegistryEntryCreateCFProperty(
                        pci,
                        key as CFString,
                        kCFAllocatorDefault,
                        0
                    )?
                    .takeRetainedValue() as? Data, data.count >= 2
                else { return nil }
                return String(
                    format: "0x%04x",
                    UInt16(data[0]) | UInt16(data[1]) << 8
                )
            }
            if let vendor = hexID("vendor-id"), let device = hexID("device-id")
            {
                ids = "\(vendor):\(device)"
            }
        }
        return (driver, model, ids)
    }

    private func addEthernetController(
        to info: inout NetworkInfo,
        controllers: [[String: Any]]
    ) {
        guard
            let controller = controllers.first(where: {
                ($0["spethernet_BSD_Device_Name"] as? String) == info.bsdName
            })
        else { return }
        info.controller = controller["_name"] as? String ?? ""
        let vendor = controller["spethernet_vendor-id"] as? String ?? ""
        let device = controller["spethernet_device-id"] as? String ?? ""
        if !vendor.isEmpty, !device.isEmpty {
            info.controllerIDs = "\(vendor):\(device)"
        }
        // "com.apple.DriverKit-AppleEthernetE1000" → "AppleEthernetE1000"
        let driver = controller["spethernet_driver"] as? String ?? ""
        info.driver =
            driver.components(separatedBy: "-").last.flatMap {
                $0.components(separatedBy: ".").last
            } ?? driver
    }

    private func addWiFiDetails(to info: inout NetworkInfo) {
        // CoreWLAN answers in milliseconds; SPAirPortDataType takes several seconds
        // (it scans nearby networks), so it is only the fallback.
        if addCoreWLANDetails(to: &info) { return }

        let root = jsonArray(
            run("system_profiler SPAirPortDataType -json 2>/dev/null"),
            key: "SPAirPortDataType"
        )
        let interfaces = root.flatMap {
            $0["spairport_airport_interfaces"] as? [[String: Any]] ?? []
        }
        guard
            let iface = interfaces.first(where: {
                ($0["_name"] as? String) == info.bsdName
            }),
            let current = iface["spairport_current_network_information"]
                as? [String: Any]
        else { return }
        // macOS redacts the SSID without Location Services permission.
        if let ssid = current["_name"] as? String,
            !ssid.lowercased().contains("redacted")
        {
            info.ssid = ssid
        }
        info.phyMode = current["spairport_network_phymode"] as? String ?? ""
        info.channel = current["spairport_network_channel"] as? String ?? ""
        if let rate = current["spairport_network_rate"] {
            info.txRate = "\(rate) Mbps"
        }
    }

    /// Wi-Fi details from CoreWLAN, formatted like system_profiler
    /// ("802.11ac", "116 (5GHz, 80MHz)", "585 Mbps"). False when CoreWLAN does not
    /// know the interface or reports no channel (e.g. some Hackintosh Wi-Fi kexts).
    private func addCoreWLANDetails(to info: inout NetworkInfo) -> Bool {
        guard !info.bsdName.isEmpty,
            let iface = CWWiFiClient.shared().interface(withName: info.bsdName),
            let wlan = iface.wlanChannel(), wlan.channelNumber > 0
        else { return false }

        // nil without Location Services permission.
        if let ssid = iface.ssid(), !ssid.isEmpty {
            info.ssid = ssid
        }

        // Raw values so newer modes (802.11be) need no availability checks.
        let phy: [Int: String] = [
            1: "802.11a", 2: "802.11b", 3: "802.11g", 4: "802.11n",
            5: "802.11ac", 6: "802.11ax", 7: "802.11be",
        ]
        info.phyMode = phy[iface.activePHYMode().rawValue] ?? ""

        let band: [Int: String] = [1: "2GHz", 2: "5GHz", 3: "6GHz"]
        let width: [Int: String] = [
            1: "20MHz", 2: "40MHz", 3: "80MHz", 4: "160MHz", 5: "320MHz",
        ]
        let details = [
            band[wlan.channelBand.rawValue], width[wlan.channelWidth.rawValue],
        ].compactMap { $0 }
        info.channel =
            details.isEmpty
            ? "\(wlan.channelNumber)"
            : "\(wlan.channelNumber) (\(details.joined(separator: ", ")))"

        let rate = iface.transmitRate()
        if rate > 0 {
            info.txRate = "\(Int(rate.rounded())) Mbps"
        }
        return true
    }

    // MARK: - Helpers

    private func primaryInterface() -> String? {
        guard
            let store = SCDynamicStoreCreate(
                nil,
                "AboutThisHack" as CFString,
                nil,
                nil
            ),
            let value = SCDynamicStoreCopyValue(
                store,
                "State:/Network/Global/IPv4" as CFString
            ) as? [String: Any]
        else { return nil }
        return value["PrimaryInterface"] as? String
    }

    /// BSD names of the interfaces whose network services all have
    /// `HiddenConfiguration` set in the SystemConfiguration preferences, the ones
    /// System Settings and `networksetup -listallnetworkservices` do not show.
    static func hiddenInterfaces() -> Set<String> {
        guard
            let prefs = SCPreferencesCreate(nil, "AboutThisHack" as CFString, nil),
            let services = SCPreferencesGetValue(prefs, "NetworkServices" as CFString)
                as? [String: [String: Any]]
        else { return [] }
        var hidden = Set<String>()
        var visible = Set<String>()
        for service in services.values {
            guard let interface = service["Interface"] as? [String: Any],
                let device = interface["DeviceName"] as? String
            else { continue }
            if interface["HiddenConfiguration"] as? Bool == true {
                hidden.insert(device)
            } else {
                visible.insert(device)
            }
        }
        return hidden.subtracting(visible)
    }

    private func ipv4Addresses(_ service: [String: Any]) -> [String] {
        if let addresses = (service["IPv4"] as? [String: Any])?["Addresses"]
            as? [String], !addresses.isEmpty
        {
            return addresses
        }
        return service["ip_address"] as? [String] ?? []
    }

    private func jsonArray(_ output: String, key: String) -> [[String: Any]] {
        guard let data = output.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else { return [] }
        return json[key] as? [[String: Any]] ?? []
    }

    /// IPv4 addresses that are not self-assigned (169.254.x.x, what macOS gives an
    /// interface without a DHCP answer, which System Settings does not show as Connected).
    static func routableIPv4(_ addresses: [String]) -> [String] {
        addresses.filter { !$0.hasPrefix("169.254.") }
    }

    /// True when `lhs` goes before `rhs`: the primary interface first, then service order
    /// (as in System Settings), then BSD name in numeric order (en2 before en10).
    static func displayOrder(
        _ lhs: [String: Any],
        _ rhs: [String: Any],
        primary: String?
    ) -> Bool {
        let lhsName = lhs["interface"] as? String ?? ""
        let rhsName = rhs["interface"] as? String ?? ""
        if let primary, (lhsName == primary) != (rhsName == primary) {
            return lhsName == primary
        }
        let lhsOrder = lhs["spnetwork_service_order"] as? Int ?? .max
        let rhsOrder = rhs["spnetwork_service_order"] as? Int ?? .max
        if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
        return lhsName.compare(rhsName, options: .numeric) == .orderedAscending
    }

    static func kind(name: String, type: String, hardware: String)
        -> NetworkKind
    {
        let name = name.lowercased()
        let type = type.lowercased()
        let hardware = hardware.lowercased()
        if type == "airport" || hardware == "airport" || name.contains("wi-fi")
        {
            return .wifi
        }
        if name.contains("iphone") || name.contains("ipad") { return .iPhone }
        if type.contains("bluetooth") || hardware.contains("bluetooth")
            || name.contains("bluetooth")
        {
            return .bluetooth
        }
        if name.contains("thunderbolt") || type == "bridge" {
            return .thunderbolt
        }
        if type == "ethernet" || hardware == "ethernet" { return .ethernet }
        return .other
    }

    private static func typeName(_ kind: NetworkKind, fallback: String)
        -> String
    {
        switch kind {
        case .ethernet:
            NSLocalizedString("network.type.ethernet", comment: "Ethernet")
        case .wifi: NSLocalizedString("network.type.wifi", comment: "Wi-Fi")
        case .iPhone:
            NSLocalizedString("network.type.iphone", comment: "iPhone USB")
        case .bluetooth:
            NSLocalizedString(
                "network.type.bluetooth",
                comment: "Bluetooth PAN"
            )
        case .thunderbolt:
            NSLocalizedString(
                "network.type.thunderbolt",
                comment: "Thunderbolt Bridge"
            )
        case .other: fallback
        }
    }
}

// MARK: - Network Changes

/// Tells when the network configuration changes: an interface connected or
/// disconnected, an address assigned, a service added, removed or reordered.
enum NetworkChanges {
    private final class Observer: @unchecked Sendable {
        let continuation: AsyncStream<Void>.Continuation
        var store: SCDynamicStore?

        init(_ continuation: AsyncStream<Void>.Continuation) {
            self.continuation = continuation
        }
    }

    /// One element per change, several in a row merged into one while the reader
    /// is busy. Stops observing when the reading task is cancelled.
    static func stream() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observer = Observer(continuation)
            var context = SCDynamicStoreContext(
                version: 0,
                info: Unmanaged.passUnretained(observer).toOpaque(),
                retain: { pointer in
                    _ = Unmanaged<Observer>.fromOpaque(pointer).retain()
                    return pointer
                },
                release: { Unmanaged<Observer>.fromOpaque($0).release() },
                copyDescription: nil
            )
            guard
                let store = SCDynamicStoreCreate(
                    nil,
                    "AboutThisHack.NetworkChanges" as CFString,
                    { _, _, info in
                        guard let info else { return }
                        Unmanaged<Observer>.fromOpaque(info)
                            .takeUnretainedValue().continuation.yield()
                    },
                    &context
                )
            else {
                continuation.finish()
                return
            }
            SCDynamicStoreSetNotificationKeys(
                store,
                [
                    "State:/Network/Global/IPv4", "Setup:/Network/Global/IPv4",
                ] as CFArray,
                [
                    "State:/Network/Interface/.*/(IPv4|Link)",
                    "Setup:/Network/Service/[^/]+",
                ] as CFArray
            )
            SCDynamicStoreSetDispatchQueue(
                store,
                DispatchQueue(label: "AboutThisHack.NetworkChanges")
            )
            observer.store = store
            continuation.onTermination = { _ in
                if let store = observer.store {
                    SCDynamicStoreSetDispatchQueue(store, nil)
                }
                observer.store = nil
            }
        }
    }
}
