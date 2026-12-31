//
//  HCDisplay.swift
//  About This Hack
//

import AppKit
import Foundation
import IOKit.graphics

/// Resolutions of a display, as System Information gives them: "Resolution" is
/// the image macOS draws (external displays) or the pixels of the panel
/// (built-in ones), "UI Looks like" the size chosen by the user.
struct DisplayResolution: Equatable, Sendable {
    /// "6016 x 3384"
    let pixels: String
    /// "3008 x 1692"
    let interface: String
    /// Apple display drawn at 2x. Displays of other brands are not Retina, even
    /// in a HiDPI mode.
    let isRetina: Bool

    init(pixels: String, interface: String, isRetina: Bool) {
        self.pixels = pixels
        self.interface = interface
        self.isRetina = isRetina
    }

    init(screen: NSScreen) {
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        interface = Self.text(Int(size.width), Int(size.height))

        let drawn = Self.text(
            Int(size.width * scale),
            Int(size.height * scale)
        )
        guard let id = screen.displayID else {
            pixels = drawn
            isRetina = false
            return
        }
        pixels =
            CGDisplayIsBuiltin(id) != 0
            ? Self.nativePixels(of: id) ?? drawn : drawn
        // 0x610: Apple in the EDID.
        isRetina = scale > 1 && CGDisplayVendorNumber(id) == 0x610
    }

    /// Lines to show: both resolutions with their labels, or only one, without
    /// label, when they are the same.
    var lines: [String] {
        let suffix = isRetina ? " Retina" : ""
        guard !pixels.isEmpty, pixels != interface else {
            return interface.isEmpty ? [] : [interface + suffix]
        }
        let pixelsLabel = NSLocalizedString(
            "display.key.resolution",
            comment: "Resolution in pixels"
        )
        let interfaceLabel = NSLocalizedString(
            "display.key.ui_looks_like",
            comment: "Resolution the interface looks like"
        )
        return [
            "\(pixelsLabel): \(pixels)\(suffix)",
            "\(interfaceLabel): \(interface)",
        ]
    }

    /// Overview value: "Name (1920 x 1080)", or the name and one line per
    /// resolution.
    func summary(name: String) -> String {
        let lines = lines
        return lines.count == 1
            ? "\(name) (\(lines[0]))"
            : ([name] + lines).joined(separator: "\n")
    }

    private static func text(_ width: Int, _ height: Int) -> String {
        "\(width) x \(height)"
    }

    /// Pixels of the panel, from its largest mode flagged as native. A scaled
    /// mode of a built-in display draws more (or fewer) pixels than it has.
    private static func nativePixels(of id: CGDirectDisplayID) -> String? {
        let options =
            [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]
        return modes?
            .filter { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }
            .max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
            .map { text($0.pixelWidth, $0.pixelHeight) }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? NSNumber)?.uint32Value
    }
}

final class HCDisplay: @unchecked Sendable {
    static let shared = HCDisplay()
    private init() {}

    private var _displayInfo: (mainDisplay: String, allDisplays: String)?
    private let displayLock = NSLock()

    private var displayInfo: (mainDisplay: String, allDisplays: String) {
        displayLock.lock()
        defer { displayLock.unlock() }

        if let cached = _displayInfo {
            return cached
        }

        let computed = computeDisplayInfo()
        _displayInfo = computed
        return computed
    }

    func reset() {
        displayLock.lock()
        defer { displayLock.unlock() }
        _displayInfo = nil
    }

    private func computeDisplayInfo() -> (
        mainDisplay: String, allDisplays: String
    ) {
        guard
            let content = HardwareCollector.shared.getCachedFileContent(
                InitGlobVar.scrFilePath
            )
        else {
            print("No display data available from HardwareCollector")
            return ("Unknown Display", "No display information available")
        }

        let lines = content.components(separatedBy: .newlines)

        // Collect display lines from ALL "Displays:" sections so that AirPlay and
        // Sidecar entries (which appear under their own virtual-GPU section in
        // system_profiler output) are included alongside the built-in display.
        var allDisplayLines: [String] = []
        var firstDisplayLines: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed == "Displays:" {
                // Record the indentation of this "Displays:" line so we know where
                // the block ends, regardless of how deeply it is nested.
                let displaysIndent = indentation(of: line)
                i += 1

                var sectionLines: [String] = []
                while i < lines.count {
                    let inner = lines[i]
                    let innerTrimmed = inner.trimmingCharacters(
                        in: .whitespaces
                    )

                    if innerTrimmed.isEmpty {
                        i += 1
                        continue
                    }

                    if indentation(of: inner) <= displaysIndent {
                        break
                    }

                    sectionLines.append(inner)
                    i += 1
                }

                if !sectionLines.isEmpty {
                    allDisplayLines.append(contentsOf: sectionLines)
                    if firstDisplayLines.isEmpty {
                        firstDisplayLines = sectionLines
                    }
                }
                continue
            }

            i += 1
        }

        guard !firstDisplayLines.isEmpty else {
            print(
                "Displays section not found in cached data, it will be retrieved later"
            )
            return ("Unknown Display", "No display information available")
        }

        return (
            getMainDisplayInfo(from: firstDisplayLines),
            getAllDisplaysInfo(from: allDisplayLines)
        )
    }

    func getDisp() -> String {
        displayInfo.mainDisplay
    }

    func getDispInfo() -> String {
        displayInfo.allDisplays
    }

    private func indentation(of line: String) -> Int {
        line.prefix(while: { $0 == " " || $0 == "\t" }).count
    }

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

    private func getMainDisplayInfo(from lines: [String]) -> String {
        var displayName = "Unknown Display"
        var resolution = "Unknown Resolution"

        guard
            let firstDisplayIndex = lines.firstIndex(where: { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.hasSuffix(":") && !trimmed.contains(": ")
            })
        else {
            return "\(displayName) (\(resolution))"
        }

        displayName = String(
            lines[firstDisplayIndex].trimmingCharacters(in: .whitespaces)
                .dropLast()
        )

        for i in (firstDisplayIndex + 1)..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":"), !trimmed.contains("Resolution:") {
                break
            }
            if let resRange = trimmed.range(of: "Resolution:") {
                let resValue = extractDimensions(
                    from: String(trimmed[resRange.upperBound...])
                )
                var scaledResolution: String?
                let maxResolutionLookAhead = 6  // The "UI Looks like:" field is expected within 6 lines after "Resolution:" in the same display block.
                for lookAheadIndex
                    in (i + 1)..<min(i + maxResolutionLookAhead, lines.count)
                {
                    let nextTrimmed = lines[lookAheadIndex].trimmingCharacters(
                        in: .whitespaces
                    )
                    if nextTrimmed.contains("Resolution:")
                        || nextTrimmed.hasSuffix(":"),
                        !nextTrimmed.contains("UI Looks like:")
                    {
                        break
                    }
                    if let uiRange = nextTrimmed.range(of: "UI Looks like:") {
                        let uiValue = extractDimensions(
                            from: String(nextTrimmed[uiRange.upperBound...])
                        )
                        if !uiValue.isEmpty {
                            scaledResolution = uiValue
                        }
                        break
                    }
                }
                let finalResolution = scaledResolution ?? resValue
                if !finalResolution.isEmpty {
                    resolution = finalResolution
                }
                break
            }
        }

        return "\(displayName) (\(resolution))"
    }

    private func getAllDisplaysInfo(from lines: [String]) -> String {
        var result = ""
        var currentSection = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasSuffix(":") {
                if !currentSection.isEmpty {
                    result += currentSection + "\n"
                }
                currentSection = "\n" + line
            } else if !trimmed.isEmpty {
                currentSection += "\n" + line
            }
        }

        if !currentSection.isEmpty {
            result += currentSection
        }

        return result.trimmingCharacters(in: .newlines)
    }
}
