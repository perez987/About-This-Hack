//
//  SystemReportExporter.swift
//  About This Hack
//
//  Exports a system report (hardware, displays, audio, Bluetooth, network,
//  storage and Thunderbolt) as Markdown, JSON or plain text, with an option to
//  hide serial numbers, MAC and IP addresses.
//  Based on SystemReportExporter from iTGower/AboutThisMac (commits 2431155, ad3bc3d).
//

import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Format

enum ReportExportFormat: String, CaseIterable, Sendable {
    case markdown = "md"
    case json = "json"
    case text = "txt"

    var label: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .json: return "JSON (.json)"
        case .text: return NSLocalizedString("report.format_text", value: "Plain Text (.txt)", comment: "")
        }
    }

    var contentType: UTType {
        switch self {
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .json: return .json
        case .text: return .plainText
        }
    }
}

// MARK: - Save Panel Accessory

/// Format menu and "hide sensitive data" checkbox shown in the save panel.
@MainActor
private final class ReportExportAccessory: NSObject {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 64))
    private let formatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let redactCheckbox = NSButton(
        checkboxWithTitle: NSLocalizedString("report.redact_sensitive", value: "Hide serial numbers, MAC and IP addresses", comment: ""),
        target: nil, action: nil
    )
    private weak var panel: NSSavePanel?

    var format: ReportExportFormat {
        ReportExportFormat.allCases[max(0, formatPopup.indexOfSelectedItem)]
    }
    var redact: Bool { redactCheckbox.state == .on }

    init(panel: NSSavePanel) {
        self.panel = panel
        super.init()
        ReportExportFormat.allCases.forEach { formatPopup.addItem(withTitle: $0.label) }
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)
        redactCheckbox.state = .on

        let label = NSTextField(labelWithString: NSLocalizedString("report.format_label", value: "Report format:", comment: ""))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        let formatRow = NSStackView(views: [label, formatPopup])
        formatRow.orientation = .horizontal
        formatRow.spacing = 8
        let stack = NSStackView(views: [formatRow, redactCheckbox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    @objc private func formatChanged() {
        guard let panel else { return }
        panel.allowedContentTypes = [format.contentType]
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        if !base.isEmpty { panel.nameFieldStringValue = "\(base).\(format.rawValue)" }
    }
}

// MARK: - Exporter

enum SystemReportExporter {

    nonisolated private static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "About This Mac"
    }

    /// Shows the save panel (as a sheet on `parentWindow` or the key window) and writes the report.
    @MainActor
    static func presentSavePanel(parentWindow: NSWindow? = nil) {
        let panel = NSSavePanel()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH'h'mm"
        panel.nameFieldStringValue = "ATH-Report-\(formatter.string(from: Date())).md"
        panel.allowedContentTypes = [ReportExportFormat.markdown.contentType]
        panel.canCreateDirectories = true
        let accessory = ReportExportAccessory(panel: panel)
        panel.accessoryView = accessory.view

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let format = accessory.format
            let redact = accessory.redact
            // As in the Audio tab: Hackintoshes show the driver and only the default devices.
            let isHackintoshAudio = AppState.shared.shouldShowAudioTab
            Task {
                let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                    Result {
                        try generateReport(format: format, redact: redact, isHackintoshAudio: isHackintoshAudio)
                            .write(to: url, atomically: true, encoding: .utf8)
                    }
                }.value
                switch result {
                case .success:
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let error):
                    let alert = NSAlert(error: error)
                    alert.runModal()
                }
            }
        }
        if let window = parentWindow ?? NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    // MARK: Report

    typealias Row = (key: String, value: String)
    private typealias Section = (title: String, rows: [Row])

    nonisolated static func generateReport(
        format: ReportExportFormat, redact: Bool, isHackintoshAudio: Bool
    ) -> String {
        let profiler = profilerJSON([
            "SPHardwareDataType", "SPSoftwareDataType", "SPDisplaysDataType",
            "SPAudioDataType", "SPBluetoothDataType", "SPNetworkDataType",
        ])
        let sections: [Section] = [
            ("Hardware & OS", hardwareRows(profiler, redact: redact)),
            ("Displays", displayRows(profiler)),
            ("Audio", (isHackintoshAudio ? audioDriverRows(HCAudio.shared.getAudioInfo()) : [])
                + audioRows(profiler, onlyDefault: isHackintoshAudio)),
            ("Bluetooth", bluetoothRows(profiler, redact: redact)),
            ("Network", networkRows(profiler, redact: redact)),
            ("Storage", storageRows()),
            ("Thunderbolt / USB4", thunderboltRows()),
        ]
        let generated = ISO8601DateFormatter().string(from: Date())

        switch format {
        case .json:
            var dict: [String: Any] = ["generated_at": generated, "redacted": redact, "app": appName]
            for section in sections {
                dict[section.title] = section.rows.map { ["name": $0.key, "value": $0.value] }
            }
            guard
                let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                let string = String(data: data, encoding: .utf8)
            else { return "{}" }
            return string

        case .markdown:
            var lines = [
                "# \(appName) — System Report", "",
                "- **Generated:** `\(generated)`",
                "- **Sensitive data hidden:** \(redact ? "Yes" : "No")",
            ]
            for section in sections {
                lines += ["", "## \(section.title)", ""]
                if section.rows.isEmpty {
                    lines.append("_None_")
                } else {
                    lines += ["| Item | Value |", "| :--- | :--- |"]
                    lines += section.rows.map { "| \(escapePipes($0.key)) | \(escapePipes($0.value)) |" }
                }
            }
            return lines.joined(separator: "\n") + "\n"

        case .text:
            var lines = ["\(appName) — System Report", "Generated: \(generated)"]
            for section in sections {
                lines += ["", "=== \(section.title.uppercased()) ==="]
                if section.rows.isEmpty { lines.append("None") }
                let width = section.rows.map(\.key.count).max() ?? 0
                lines += section.rows.map { $0.key.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + $0.value }
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    // MARK: Sections

    nonisolated private static func hardwareRows(_ root: [String: Any], redact: Bool) -> [Row] {
        let hw = (root["SPHardwareDataType"] as? [[String: Any]])?.first ?? [:]
        let sw = (root["SPSoftwareDataType"] as? [[String: Any]])?.first ?? [:]
        let computerName = Host.current().localizedName ?? "Mac"
        let serial = (hw["serial_number"] as? String) ?? "—"
        var rows: [Row] = [
            ("Computer Name", redact ? "Mac" : computerName),
            ("macOS", (sw["os_version"] as? String) ?? ProcessInfo.processInfo.operatingSystemVersionString),
            ("Model", [hw["machine_name"] as? String, (hw["machine_model"] as? String) ?? sysctlString("hw.model")]
                .compactMap { $0 }.joined(separator: " · ")),
            ("Processor", (hw["chip_type"] as? String) ?? (hw["cpu_type"] as? String) ?? sysctlString("machdep.cpu.brand_string") ?? "—"),
        ]
        if let cores = hw["number_processors"] {
            // Apple silicon: "proc 10:0:4:6" = total, ?, performance, efficiency
            let counts = "\(cores)".replacingOccurrences(of: "proc ", with: "").split(separator: ":").map(String.init)
            let text = counts.count >= 3
                ? "\(counts[0]) (\(counts[counts.count - 2]) P + \(counts[counts.count - 1]) E)"
                : counts.joined()
            rows.append(("Cores", text))
        }
        rows.append(("Memory", (hw["physical_memory"] as? String)
            ?? ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)))
        if let firmware = hw["boot_rom_version"] as? String { rows.append(("System Firmware", firmware)) }
        rows.append(("Serial Number", redact ? mask(serial) : serial))
        if let uptime = sw["uptime"] as? String { rows.append(("Uptime", uptime.replacingOccurrences(of: "up ", with: ""))) }
        return rows
    }

    nonisolated private static func displayRows(_ root: [String: Any]) -> [Row] {
        ((root["SPDisplaysDataType"] as? [[String: Any]]) ?? []).flatMap { gpu -> [Row] in
            var gpuInfo = [(gpu["sppci_cores"] as? String).map { "\($0) cores" }, gpu["spdisplays_vram"] as? String, gpu["spdisplays_vram_shared"] as? String]
                .compactMap { $0 }.joined(separator: " · ")
            if gpuInfo.isEmpty { gpuInfo = "—" }
            var rows: [Row] = [("Graphics: \((gpu["sppci_model"] as? String) ?? "GPU")", gpuInfo)]
            for display in (gpu["spdisplays_ndrvs"] as? [[String: Any]]) ?? [] {
                let resolution = (display["_spdisplays_resolution"] as? String) ?? (display["spdisplays_resolution"] as? String) ?? "—"
                rows.append(((display["_name"] as? String) ?? "Display", resolution))
            }
            return rows
        }
    }

    /// "SimpleHDA · Realtek ALC1220", as the first card of the Hackintosh Audio tab.
    nonisolated static func audioDriverRows(_ info: AudioInfo) -> [Row] {
        guard !info.driver.isEmpty else { return [] }
        return [("Driver", [info.driver, info.codecName].filter { !$0.isEmpty }.joined(separator: " · "))]
    }

    /// `onlyDefault` leaves out the devices that are not the output or input in use.
    nonisolated static func audioRows(_ root: [String: Any], onlyDefault: Bool) -> [Row] {
        ((root["SPAudioDataType"] as? [[String: Any]]) ?? [])
            .flatMap { ($0["_items"] as? [[String: Any]]) ?? [] }
            .compactMap { device in
                guard let name = device["_name"] as? String else { return nil }
                let isOutput = device["coreaudio_default_audio_output_device"] != nil
                let isInput = device["coreaudio_default_audio_input_device"] != nil
                guard isOutput || isInput || !onlyDefault else { return nil }
                var parts: [String] = []
                if let maker = device["coreaudio_device_manufacturer"] as? String { parts.append(maker) }
                if let rate = device["coreaudio_device_srate"] { parts.append("\(rate) Hz") }
                if isOutput { parts.append("Default output") }
                if isInput { parts.append("Default input") }
                return (AppleHDAAudioName.localized(name), parts.isEmpty ? "—" : parts.joined(separator: " · "))
            }
    }

    /// The controller and the connected devices, as in the Bluetooth tab; those only
    /// paired are left out.
    nonisolated static func bluetoothRows(_ root: [String: Any], redact: Bool) -> [Row] {
        var rows: [Row] = []
        for entry in (root["SPBluetoothDataType"] as? [[String: Any]]) ?? [] {
            if let controller = entry["controller_properties"] as? [String: Any] {
                let state = (controller["controller_state"] as? String)?.replacingOccurrences(of: "attrib_", with: "") ?? "—"
                var parts = [state]
                if let chip = controller["controller_chipset"] as? String { parts.append(chip) }
                if let firmware = controller["controller_firmwareVersion"] as? String { parts.append("FW \(firmware)") }
                if !redact, let address = controller["controller_address"] as? String { parts.append(address) }
                rows.append(("Controller", parts.joined(separator: " · ")))
            }
            for device in (entry["device_connected"] as? [[String: Any]]) ?? [] {
                for (name, raw) in device {
                    let props = raw as? [String: Any] ?? [:]
                    var parts = ["Connected"]
                    if let battery = props["device_batteryLevelMain"] as? String { parts.append("Battery \(battery)") }
                    if !redact, let address = props["device_address"] as? String { parts.append(address) }
                    rows.append((name, parts.joined(separator: " · ")))
                }
            }
        }
        return rows
    }

    nonisolated private static func networkRows(_ root: [String: Any], redact: Bool) -> [Row] {
        ((root["SPNetworkDataType"] as? [[String: Any]]) ?? []).compactMap { service in
            let name = (service["_name"] as? String) ?? "Interface"
            let bsd = (service["interface"] as? String) ?? ""
            let ipv4 = ((service["IPv4"] as? [String: Any])?["Addresses"] as? [String])?.first
            guard ipv4 != nil || !bsd.isEmpty else { return nil }
            var parts = [bsd.isEmpty ? nil : bsd, (service["hardware"] as? String)].compactMap { $0 }
            if let ip = ipv4 {
                parts.append("IP " + (redact ? "•••.•••.•••.\(ip.split(separator: ".").last ?? "x")" : ip))
            } else {
                parts.append("Inactive")
            }
            if !redact, let mac = (service["Ethernet"] as? [String: Any])?["MAC Address"] as? String {
                parts.append("MAC \(mac)")
            }
            if let dns = ((service["DNS"] as? [String: Any])?["ServerAddresses"] as? [String]), !dns.isEmpty {
                parts.append("DNS " + (redact ? "hidden" : dns.joined(separator: ", ")))
            }
            return (name, parts.joined(separator: " · "))
        }
    }

    nonisolated private static func storageRows() -> [Row] {
        let keys: [URLResourceKey] = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedFormatDescriptionKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return [] }
        return urls.compactMap { url in
            guard
                let values = try? url.resourceValues(forKeys: Set(keys)),
                let name = values.volumeName,
                let total = values.volumeTotalCapacity, total > 0
            else { return nil }
            let free = ByteCountFormatter.string(fromByteCount: values.volumeAvailableCapacityForImportantUsage ?? 0, countStyle: .file)
            let size = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
            let fileSystem = values.volumeLocalizedFormatDescription ?? "—"
            return ("\(name) (\(url.path))", "\(fileSystem) · \(size) · \(free) available")
        }
    }

    nonisolated private static func thunderboltRows() -> [Row] {
        ThunderboltBusInspector.buses().map { bus in
            var parts: [String] = []
            if bus.isPCIeTunnelOnly {
                // Controller without a macOS bus: ports and what each tunnels.
                parts.append("PCIe tunnel only, no macOS bus")
                parts.append(bus.receptacles.map { receptacle in
                    let device = bus.devices.first { $0.port == receptacle.id }
                    let text = device.map { [$0.name, $0.chip].compactMap { $0 }.joined(separator: " — ") } ?? "Empty"
                    return "Port \(receptacle.id): \(text)"
                }.joined(separator: "; "))
                return ("\(bus.kind) — \(bus.name)", parts.joined(separator: " · "))
            }
            if bus.receptacles.count > 1 {
                parts.append(bus.receptacles.map { "Port \($0.id) \($0.speed ?? "—")" }.joined(separator: ", "))
            } else {
                parts.append(bus.speed ?? bus.kind)
                if let port = bus.port { parts.append("Port \(port)") }
            }
            parts.append(bus.devices.isEmpty
                ? "No devices"
                : bus.devices.map { device in
                    var text = [device.name, device.vendor].compactMap { $0 }.joined(separator: " — ")
                    if bus.receptacles.count > 1, let port = device.port { text += " (Port \(port))" }
                    return text
                }.joined(separator: "; "))
            return ("\(bus.kind) Bus \(bus.number)", parts.joined(separator: " · "))
        }
    }

    // MARK: Helpers

    nonisolated private static func profilerJSON(_ dataTypes: [String]) -> [String: Any] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = dataTypes + ["-json", "-detailLevel", "basic"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    nonisolated private static func sysctlString(_ name: String) -> String? {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        sysctlbyname(name, &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Escapes the column separator of a Markdown table cell.
    nonisolated private static func escapePipes(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
    }

    /// "C02XK1ABCDEF" -> "C0••••••••EF"
    nonisolated private static func mask(_ value: String) -> String {
        guard value.count > 4 else { return value }
        return String(value.prefix(2)) + String(repeating: "•", count: value.count - 4) + String(value.suffix(2))
    }
}
