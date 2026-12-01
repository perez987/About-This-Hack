//
//  HardwareCollector.swift
//  HardwareCollector
//

import AppKit
import Foundation
import IOKit

class HardwareCollector {
    nonisolated(unsafe) static let shared = HardwareCollector()
    private init() {}

    private struct DisplaySnapshot {
        let name: String
        let resolution: String
        let refreshRate: String
        /// Connection token derived from the system_profiler block itself
        /// ("builtin", "airplay", "sidecar", "hdmi"…), empty when not reported.
        let connectionHint: String
        /// "Display Serial Number:" value, used to match IOKit framebuffer entries.
        let serial: String
    }

    /// An active display found under an IOFramebuffer in the IORegistry
    /// (Hackintosh AMD/Intel framebuffers and Intel Macs).
    private struct FramebufferDisplay {
        let edidName: String
        let edidSerial: String
        let connection: String
    }

    // File content cache
    private var fileContentCache: [String: String] = [:]
    private let cacheLock = NSLock()

    // Thread-safe flag for getAllData()
    private var _dataHasBeenSet = false
    private let dataInitLock = NSLock()
    var dataHasBeenSet: Bool {
        get {
            dataInitLock.lock()
            defer { dataInitLock.unlock() }
            return _dataHasBeenSet
        }
        set {
            dataInitLock.lock()
            defer { dataInitLock.unlock() }
            _dataHasBeenSet = newValue
        }
    }

    var numberOfDisplays = NSScreen.screens.count
    var displayRes: [String] = []
    var displayRefreshRates: [String] = []
    var displayNames: [String] = []
    /// Connection token per display ("builtin", "hdmi", "displayport", "dvi", "vga",
    /// "svideo", "thunderbolt", "airplay", "sidecar"), or "" when unknown.
    var displayConnections: [String] = []
    var storageType = false
    var storageData = ""
    var storagePercent = 0.0
    var deviceLocation = ""
    var deviceProtocol = ""
    var hasBuiltInDisplay = false

    func getCachedFileContent(_ path: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }

        if let cached = fileContentCache[path] {
            return cached
        }

        guard let content = try? String(contentsOfFile: path, encoding: .utf8),
            !content.isEmpty
        else {
            return nil
        }

        fileContentCache[path] = content
        return content
    }

    /// Store content directly into the file cache under the given path key.
    /// Used as a fallback to populate the cache from a freshly-run command
    /// when the corresponding on-disk file was not written in time.
    func storeCachedFileContent(_ path: String, content: String) {
        guard !content.isEmpty else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        fileContentCache[path] = content
    }

    func clearCache() {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        fileContentCache.removeAll()

        // Reset lazy properties in hardware collectors
        HCGPU.shared.reset()
        HCDisplay.shared.reset()
    }

    func getAllData() {
        guard !dataHasBeenSet else { return }

        // Clear cache to ensure we read fresh data files
        clearCache()

        // Prefetch commonly used files first
        let commonFiles = [
            InitGlobVar.hwFilePath,
            InitGlobVar.bootvolnameFilePath,
            InitGlobVar.storagedataFilePath,
            InitGlobVar.sysmemFilePath,
            InitGlobVar.bootvollistFilePath,
            InitGlobVar.oclpXmlFilePath,
        ]

        for path in commonFiles {
            _ = getCachedFileContent(path)
        }

        // Run system_profiler SPDisplaysDataType directly (no intermediate file) and
        // populate the cache so that all GPU/display lookups via getCachedFileContent
        // find the data without touching the file system.
        let scrContent = run("system_profiler SPDisplaysDataType 2>/dev/null")
        if !scrContent.isEmpty {
            storeCachedFileContent(InitGlobVar.scrFilePath, content: scrContent)
        }

        // Initialize all hardware collectors in a specific order
        HCVersion.shared.getVersion()
        HCMacModel.shared.getMacModel()
        _ = HCCPU.shared.getCPU()
        _ = HCRAM.shared.getRam()
        _ = HCStartupDisk.shared.getStartupDisk()
        _ = HCDisplay.shared.getDisp()
        _ = HCGPU.shared.getGPU()

        // Initialize display and storage info
        hasBuiltInDisplay = checkForBuiltInDisplay()
        displayRes = getDisplayRes()
        displayRefreshRates = getDisplayRefreshRates()
        displayNames = getDisplayNames()
        displayConnections = getDisplayConnections()
        // Use whichever source reports more displays.  system_profiler is preferred
        // because it includes AirPlay / Sidecar displays that were not always present
        // in NSScreen.screens on older macOS releases, but on macOS 15+ NSScreen also
        // lists them.  Taking the max ensures neither source causes a display to be
        // silently dropped.
        numberOfDisplays = max(
            displayNames.isEmpty ? 0 : displayNames.count,
            NSScreen.screens.count
        )
        (storageType, storageData, storagePercent) = getStorageInfo()

        // Pre-warm HCSerialNumber on the background thread.  Its lazy var reads
        // hwFilePath from the cache; doing this here guarantees that the cache is
        // already populated and that the lazy var is never initialized from the main
        // thread where a cache miss would silently result in an empty serial number.
        _ = HCSerialNumber.shared.getSerialNumber()

        // Pre-warm HCBootloader lazy vars here on the background thread so that
        // their internal run() calls never execute on the main thread.  Without
        // this pre-warming, the lazy vars are initialized on first access inside
        // OverviewViewModel.init(), which is invoked during a SwiftUI body-
        // evaluation pass on the main thread.  run() calls task.waitUntilExit(),
        // which pumps the run loop, allowing a pending task(id:) continuation to
        // write @State while SwiftUI is still in its render pass, triggering
        // "precondition failure: setting value during update: 536" → SIGABRT.
        _ = HCBootloader.shared.getBootloader()
        _ = HCBootloader.shared.getBootargs()

        // Pre-warm HCAudio on the background thread for the same reasons.
        _ = HCAudio.shared.getAudioInfo()

        // HCNetwork is pre-warmed separately (HCNetwork.prewarmInBackground(), started in
        // AppState.startLoading()) so it never delays isDataLoaded.

        dataHasBeenSet = true
    }

    func refreshDisplayData() {
        let scrContent = run("system_profiler SPDisplaysDataType 2>/dev/null")
        guard !scrContent.isEmpty else { return }

        storeCachedFileContent(InitGlobVar.scrFilePath, content: scrContent)
        HCDisplay.shared.reset()
        HCGPU.shared.reset()

        hasBuiltInDisplay = checkForBuiltInDisplay()
        displayNames = getDisplayNames()
        displayRes = getDisplayRes()
        displayRefreshRates = getDisplayRefreshRates()
        displayConnections = getDisplayConnections()
        numberOfDisplays = max(
            displayNames.isEmpty ? 0 : displayNames.count,
            NSScreen.screens.count
        )
    }

    /// Extracts the pixel-dimensions portion from a resolution field value string,
    /// stripping any trailing "(…)" parenthesised annotations and "@ XX Hz" refresh-rate suffix.
    private func extractDimensions(from fieldValue: String) -> String {
        var value =
            fieldValue
            .components(separatedBy: "(").first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if let atRange = value.range(
            of: #"\s*@\s*[\d.]+ ?Hz"#,
            options: .regularExpression
        ) {
            value = String(value[..<atRange.lowerBound]).trimmingCharacters(
                in: .whitespaces
            )
        }
        return value
    }

    private func getDisplayRes() -> [String] {
        getDisplaySnapshots().map(\.resolution)
    }

    private func getDisplayRefreshRates() -> [String] {
        getDisplaySnapshots().map(\.refreshRate)
    }

    private func getDisplayNames() -> [String] {
        getDisplaySnapshots().map(\.name)
    }

    // MARK: - Display connection type

    /// Resolves the connection type of every display reported by system_profiler,
    /// in the same order as `displayNames`.
    ///
    /// Sources, in priority order:
    /// 1. The system_profiler block (built-in, AirPlay, Sidecar, "Connection Type:").
    /// 2. The `connector-type` of the IOFramebuffer the display hangs from,
    ///    matched by EDID product name or serial number.
    /// 3. The EDID itself (analog input → VGA; EDID 1.4 interface field).
    private func getDisplayConnections() -> [String] {
        let snapshots = getDisplaySnapshots()
        guard !snapshots.isEmpty else { return [] }

        var connections = snapshots.map(\.connectionHint)
        var framebuffers = framebufferDisplays()

        for index in connections.indices where connections[index].isEmpty {
            let name = normalized(snapshots[index].name)
            let serial = normalized(snapshots[index].serial)
            if let match = framebuffers.firstIndex(where: {
                (!name.isEmpty && normalized($0.edidName) == name)
                    || (!serial.isEmpty && normalized($0.edidSerial) == serial)
            }) {
                connections[index] = framebuffers[match].connection
                framebuffers.remove(at: match)
            }
        }

        // A single unmatched framebuffer display and a single unresolved display:
        // they must be the same one (e.g. system_profiler shows a localized name).
        let unresolved = connections.indices.filter { connections[$0].isEmpty }
        if unresolved.count == 1, framebuffers.count == 1 {
            connections[unresolved[0]] = framebuffers[0].connection
        }

        return connections
    }

    private func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func displayFieldValue(_ label: String, from lines: [String])
        -> String
    {
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let range = trimmed.range(of: label) {
                return String(trimmed[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    private func displayConnectionHint(name: String, from lines: [String])
        -> String
    {
        let block = lines.joined(separator: "\n").lowercased()
        let lowerName = name.lowercased()

        if block.contains("connection type: internal")
            || block.contains("display type: built-in")
        {
            return "builtin"
        }
        if lowerName.contains("sidecar") || block.contains("sidecar") {
            return "sidecar"
        }
        if lowerName.contains("airplay")
            || block.contains("connection type: airplay")
        {
            return "airplay"
        }

        let reported = displayFieldValue("Connection Type:", from: lines)
            .lowercased()
        if reported.contains("displayport") { return "displayport" }
        if reported.contains("hdmi") { return "hdmi" }
        if reported.contains("dvi") { return "dvi" }
        if reported.contains("vga") { return "vga" }
        if reported.contains("thunderbolt") { return "thunderbolt" }
        return ""
    }

    /// Walks every IOFramebuffer and returns those with an attached display
    /// (an AppleDisplay child carrying an EDID), together with the port's
    /// `connector-type`.  On Apple Silicon there are no IOFramebuffer services,
    /// so this simply returns an empty array.
    private func framebufferDisplays() -> [FramebufferDisplay] {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching("IOFramebuffer"),
                &iterator
            ) == KERN_SUCCESS
        else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var result: [FramebufferDisplay] = []
        while true {
            let framebuffer = IOIteratorNext(iterator)
            if framebuffer == 0 { break }
            defer { IOObjectRelease(framebuffer) }

            // The EDID lives in the AppleDisplay below display0; ports with no
            // monitor attached have no such child and are skipped.
            guard
                let edid = IORegistryEntrySearchCFProperty(
                    framebuffer,
                    kIOServicePlane,
                    "IODisplayEDID" as CFString,
                    kCFAllocatorDefault,
                    IOOptionBits(kIORegistryIterateRecursively)
                ) as? Data, edid.count >= 128
            else {
                continue
            }

            let connectorValue = IORegistryEntryCreateCFProperty(
                framebuffer,
                "connector-type" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue()

            let connection =
                connectionFromConnectorType(registryInteger(connectorValue))
                ?? connectionFromEDID(edid)
                ?? ""

            result.append(
                FramebufferDisplay(
                    edidName: edidDescriptorText(edid, tag: 0xFC),
                    edidSerial: edidDescriptorText(edid, tag: 0xFF),
                    connection: connection
                )
            )
        }
        return result
    }

    private func registryInteger(_ value: CFTypeRef?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let data = value as? Data, !data.isEmpty, data.count <= 8 {
            // Little-endian raw property data
            return data.reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        return nil
    }

    /// Maps the framebuffer `connector-type` (as used by Apple's AMD/Intel
    /// framebuffers and WhateverGreen) to a connection token.
    private func connectionFromConnectorType(_ type: Int?) -> String? {
        guard let type, type > 0 else { return nil }
        if type & 0x800 != 0 { return "hdmi" }
        if type & 0x400 != 0 { return "displayport" }
        if type & (0x004 | 0x200 | 0x2000) != 0 { return "dvi" }
        if type & 0x010 != 0 { return "vga" }
        if type & 0x080 != 0 { return "svideo" }
        if type & 0x002 != 0 { return "builtin" }
        return nil
    }

    /// Fallback based on the EDID "Video input definition" byte (offset 20).
    private func connectionFromEDID(_ edid: Data) -> String? {
        let bytes = [UInt8](edid)
        guard bytes.count >= 128 else { return nil }
        let input = bytes[20]
        // Bit 7 clear: analog input
        if input & 0x80 == 0 { return "vga" }
        // The digital interface field only exists in EDID 1.4 and later
        guard bytes[18] == 1, bytes[19] >= 4 else { return nil }
        switch input & 0x0F {
        case 0x1: return "dvi"
        case 0x2, 0x3: return "hdmi"
        case 0x5: return "displayport"
        default: return nil
        }
    }

    /// Reads an EDID display descriptor text (0xFC = product name, 0xFF = serial).
    private func edidDescriptorText(_ edid: Data, tag: UInt8) -> String {
        let bytes = [UInt8](edid)
        for offset in [54, 72, 90, 108] where offset + 18 <= bytes.count {
            guard bytes[offset] == 0, bytes[offset + 1] == 0,
                bytes[offset + 2] == 0, bytes[offset + 3] == tag
            else { continue }
            let text = bytes[(offset + 5)..<(offset + 18)]
                .prefix { $0 != 0x0A && $0 != 0x00 }
            return String(decoding: text, as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    private func checkForBuiltInDisplay() -> Bool {
        guard let content = getCachedFileContent(InitGlobVar.scrFilePath) else {
            return false
        }
        let lower = content.lowercased()
        return lower.contains("connection type: internal")
            || lower.contains("display type: built-in")
    }

    private func getDisplaySnapshots() -> [DisplaySnapshot] {
        guard let content = getCachedFileContent(InitGlobVar.scrFilePath) else {
            return []
        }

        let lines = content.components(separatedBy: .newlines)
        var snapshots: [DisplaySnapshot] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            guard trimmed == "Displays:" else {
                i += 1
                continue
            }

            let displaysIndent = line.prefix(while: { $0 == " " || $0 == "\t" })
                .count
            i += 1

            while i < lines.count {
                let displayLine = lines[i]
                let displayTrimmed = displayLine.trimmingCharacters(
                    in: .whitespaces
                )

                if displayTrimmed.isEmpty {
                    i += 1
                    continue
                }

                let displayIndent = displayLine.prefix(while: {
                    $0 == " " || $0 == "\t"
                }).count
                if displayIndent <= displaysIndent {
                    break
                }

                if displayTrimmed.hasSuffix(":"), !displayTrimmed.contains(": ")
                {
                    let displayName = String(displayTrimmed.dropLast())
                    let blockIndent = displayIndent
                    var blockLines: [String] = []
                    i += 1

                    while i < lines.count {
                        let blockLine = lines[i]
                        let blockTrimmed = blockLine.trimmingCharacters(
                            in: .whitespaces
                        )

                        if blockTrimmed.isEmpty {
                            i += 1
                            continue
                        }

                        let indent = blockLine.prefix(while: {
                            $0 == " " || $0 == "\t"
                        }).count
                        if indent <= blockIndent {
                            break
                        }

                        blockLines.append(blockLine)
                        i += 1
                    }

                    snapshots.append(
                        DisplaySnapshot(
                            name: displayName,
                            resolution: displayResolution(from: blockLines),
                            refreshRate: displayRefreshRate(from: blockLines),
                            connectionHint: displayConnectionHint(
                                name: displayName,
                                from: blockLines
                            ),
                            serial: displayFieldValue(
                                "Display Serial Number:",
                                from: blockLines
                            )
                        )
                    )
                    continue
                }

                i += 1
            }
        }

        return snapshots
    }

    private func displayResolution(from lines: [String]) -> String {
        var resolutionValue = ""
        var scaledResolution = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if resolutionValue.isEmpty,
                let resRange = trimmed.range(of: "Resolution:")
            {
                resolutionValue = extractDimensions(
                    from: String(trimmed[resRange.upperBound...])
                )
                continue
            }

            if scaledResolution.isEmpty,
                let uiRange = trimmed.range(of: "UI Looks like:")
            {
                scaledResolution = extractDimensions(
                    from: String(trimmed[uiRange.upperBound...])
                )
            }
        }

        return scaledResolution.isEmpty ? resolutionValue : scaledResolution
    }

    private func displayRefreshRate(from lines: [String]) -> String {
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            for label in ["Resolution:", "UI Looks like:"] {
                guard let range = trimmed.range(of: label) else { continue }
                let value = String(trimmed[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                if let match = value.range(
                    of: #"@\s*[\d.]+ ?Hz"#,
                    options: .regularExpression
                ) {
                    let refreshRate = String(value[match])
                        .replacingOccurrences(of: "@", with: "")
                        .trimmingCharacters(in: .whitespaces)
                        .replacingOccurrences(
                            of: #"(\d)Hz"#,
                            with: "$1 Hz",
                            options: .regularExpression
                        )
                    return normalizeRefreshRate(refreshRate)
                }
            }
        }

        return ""
    }

    private func normalizeRefreshRate(_ refreshRate: String) -> String {
        let numeric =
            refreshRate
            .replacingOccurrences(of: "Hz", with: "")
            .trimmingCharacters(in: .whitespaces)

        guard let hz = Double(numeric), hz > 0 else {
            return refreshRate
        }

        return "\(Int(hz.rounded())) Hz"
    }

    private func getStorageInfo() -> (Bool, String, Double) {
        var lines: [String] = []
        var contentStr = ""

        if let content = getCachedFileContent(InitGlobVar.bootvolnameFilePath) {
            contentStr = content
            lines = content.components(separatedBy: .newlines)
            deviceProtocol =
                lines.first { $0.contains("Protocol:") }?.components(
                    separatedBy: ":"
                ).last?.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(
                    of: " fabric$",
                    with: "",
                    options: [.regularExpression, .caseInsensitive]
                ) ?? "Unknown"
            deviceLocation =
                lines.first { $0.contains("Device Location:") }?.components(
                    separatedBy: ":"
                ).last?.trimmingCharacters(in: .whitespaces) ?? "Unknown"
        }

        let isSSd = contentStr.contains("Solid State: Yes")
        let (sizeGB, availableGB) = parseStorageSize(lines)
        let percent = sizeGB > 0 ? availableGB / sizeGB : 0.0
        let percentFree = String(format: "%.2f", percent * 100)

        let storageInfo = """
            \(HCStartupDisk.shared.getStartupDisk()) (\(deviceLocation) \(deviceProtocol))
            \(String(format: "%.2f", sizeGB)) GB (\(String(format: "%.2f", availableGB)) GB \(NSLocalizedString("storage.available", comment: "Available storage label")) - \(percentFree)%)
            """

        return (isSSd, storageInfo, 1 - percent)
    }

    private func parseStorageSize(_ lines: [String]) -> (Double, Double) {
        // On APFS volumes `diskutil info /` reports "Total Space: N/A" and
        // "Free Space: N/A" before the real "Container Total Space:" and
        // "Container Free Space:" lines.  Skip any line whose value is "N/A"
        // so that we fall through to the Container* fields.
        let sizeLine =
            lines.first { $0.contains("Total Space:") && !$0.contains("N/A") }?
            .components(separatedBy: ":").last?.trimmingCharacters(
                in: .whitespaces
            ) ?? "0 B"
        let availableLine =
            lines.first { $0.contains("Free Space:") && !$0.contains("N/A") }?
            .components(separatedBy: ":").last?.trimmingCharacters(
                in: .whitespaces
            ) ?? "0 B"

        let (size, sizeUnit) = parseSize(sizeLine)
        let (available, availableUnit) = parseSize(availableLine)

        let sizeGB = convertToGB(size, unit: sizeUnit)
        let availableGB = convertToGB(available, unit: availableUnit)

        // Fallback: diskutil info / may fail on some Hackintosh configurations
        // (e.g. outputting "Could not find disk for /") leaving the parsed values
        // at zero. In that case, use Foundation URL resource values to read
        // disk capacity directly — this always works regardless of diskutil output.
        if sizeGB == 0 {
            return parseStorageSizeFromURL()
        }

        return (sizeGB, availableGB)
    }

    private func parseStorageSizeFromURL() -> (Double, Double) {
        let bytesPerGB: Double = 1_000_000_000
        let url = URL(fileURLWithPath: "/")
        guard
            let values = try? url.resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            ]),
            let totalBytes = values.volumeTotalCapacity,
            totalBytes > 0
        else {
            return (0, 0)
        }
        let availableBytes = values.volumeAvailableCapacity ?? 0
        let sizeGB = Double(totalBytes) / bytesPerGB
        let availableGB = Double(availableBytes) / bytesPerGB
        return (sizeGB, availableGB)
    }

    private func parseSize(_ sizeString: String) -> (Double, String) {
        let components = sizeString.components(separatedBy: .whitespaces)
        guard components.count >= 2, let size = Double(components[0]) else {
            return (0, "B")
        }
        return (size, components[1])
    }

    private func convertToGB(_ size: Double, unit: String) -> Double {
        switch unit.uppercased() {
        case "B": size / 1_000_000_000
        case "KB": size / 1_000_000
        case "MB": size / 1000
        case "GB": size
        case "TB": size * 1000
        default: size
        }
    }
}
