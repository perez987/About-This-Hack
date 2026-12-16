//
//  ViewControllerTemperatures.swift
//  About This Hack
//
//  SwiftUI Temperatures tab: one row per temperature sensor (CPU, GPU, SSD…),
//  refreshed every two seconds while the tab is shown. Based on the sensors
//  tab of the upstream AboutThisMac project, temperatures only.
//

import AppKit
import SwiftUI

// MARK: - Temperatures View

struct TemperaturesView: View {
    @EnvironmentObject private var appState: AppState
    @State private var readings: [TemperatureReading]?
    @State private var hoveredID: String?

    private static let refreshInterval: UInt64 = 2_000_000_000

    var body: some View {
        Group {
            if let readings {
                content(readings)
            } else {
                LoadingView()
            }
        }
        .task {
            // Ends on its own when the tab disappears (the task is cancelled).
            while !Task.isCancelled {
                let fresh = await Task.detached(priority: .userInitiated) {
                    HCTemperatures.read()
                }.value
                if fresh != readings {
                    readings = fresh
                }
                try? await Task.sleep(nanoseconds: Self.refreshInterval)
            }
        }
    }

    private func content(_ readings: [TemperatureReading]) -> some View {
        VStack(spacing: 0) {
            Spacer()
            if readings.isEmpty {
                Text(
                    NSLocalizedString(
                        "temperatures.none",
                        comment: "No temperature sensors"
                    )
                )
                .font(.system(size: 13))
                .foregroundColor(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(readings) { reading in
                            row(reading)
                        }
                    }
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        // Keep the block slightly above center, clear of the window's bottom edge.
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ reading: TemperatureReading) -> some View {
        let isHovered = hoveredID == reading.id
        let color = TemperatureColor.color(for: reading.celsius)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: reading.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24, height: 24, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(NSLocalizedString(reading.kind.titleKey, comment: "Temperature sensor"))
                    .font(.system(size: 13, weight: .medium))
                if let detail = reading.detail
                    ?? SensorDetails.detail(for: reading.kind, snapshot: appState.overviewData)
                {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            Text(String(format: "%.1f °C", reading.celsius))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundColor(color)
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
                .padding(.trailing, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
        )
        .onHover { hovering in
            hoveredID = hovering ? reading.id : nil
        }
    }
}

// MARK: - Sensor Details

/// Second line of the CPU, GPU and memory rows, simplified from the Overview
/// values: the CPU and GPU model, the memory type.
enum SensorDetails {
    static func detail(for kind: TemperatureSensorKind, snapshot: OverviewSnapshot?) -> String? {
        guard let snapshot else { return nil }
        switch kind {
        case .cpu: return cpuModel(snapshot.cpu)
        case .gpu: return gpuModel(snapshot.graphics)
        case .ram: return memoryType(snapshot.ram)
        default: return nil
        }
    }

    /// "Apple M4 (10 cores)" → "Apple M4";
    /// "8x Intel Core i9-9900K CPU @ 3.60GHz" → "Intel Core i9-9900K";
    /// "16x AMD Ryzen 9 5950X 16-Core Processor" → "AMD Ryzen 9 5950X".
    static func cpuModel(_ value: String) -> String? {
        var model = value
        if let at = model.range(of: " @") {
            model = String(model[..<at.lowerBound])
        }
        for pattern in [#"^\d+x\s+"#, #"\s*\([^)]*\)\s*$"#, #"\s+\d+-Core\b"#,
                        #"\s+(CPU|Processor)\s*$"#] {
            model = model.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return cleaned(model)
    }

    /// First GPU only, without its details: "Apple M4 (10-Core, Metal 4)" →
    /// "Apple M4"; "Radeon RX 580 8 GB (Metal 3); UHD Graphics 630 (Metal 3)" →
    /// "Radeon RX 580".
    static func gpuModel(_ value: String) -> String? {
        var model = value.components(separatedBy: "; ").first ?? value
        for pattern in [#"\s*\([^)]*\)\s*$"#, #"\s+\d+\s*[GM]B\s*$"#] {
            model = model.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return cleaned(model)
    }

    /// "16 GB LPDDR5" → "LPDDR5"; "32 GB 2667 MHz DDR4" → "DDR4".
    static func memoryType(_ value: String) -> String? {
        value.split(separator: " ").last {
            $0.uppercased().contains("DDR") || $0.uppercased().hasPrefix("HBM")
        }.map(String.init)
    }

    private static func cleaned(_ value: String) -> String? {
        let text = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text != "⎯", !text.hasPrefix("Unknown") else { return nil }
        return text
    }
}

// MARK: - Temperature Colors

/// Green / orange / red by temperature, with a darker shade in light mode so
/// the value stays readable on a light background (the system green is too
/// pale there) and the bright shade in dark mode.
enum TemperatureColor {
    static func color(for celsius: Double) -> Color {
        if celsius < 55 { return normal }
        if celsius < 75 { return warm }
        return hot
    }

    static let normal = dynamic(light: 0x1A7F37, dark: 0x32D74B)
    static let warm = dynamic(light: 0xB25000, dark: 0xFF9F0A)
    static let hot = dynamic(light: 0xC4261D, dark: 0xFF453A)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return rgb(isDark ? dark : light)
            }
        )
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
