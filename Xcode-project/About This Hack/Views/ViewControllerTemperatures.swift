//
//  ViewControllerTemperatures.swift
//  About This Hack
//
//  SwiftUI Temperatures tab, refreshed every two seconds while it is shown.
//  Real Macs: one row per temperature sensor (CPU, GPU, SSD…). Hackintoshes,
//  where it is called Sensors: CPU and GPU temperatures, main fan and power.
//  Both end with the chart of the CPU and GPU temperatures. Based on the
//  sensors tab of the upstream AboutThisMac project.
//

import AppKit
import SwiftUI

// MARK: - Temperatures View

struct TemperaturesView: View {
    let isHackintosh: Bool

    @EnvironmentObject private var appState: AppState
    @StateObject private var sampler = TemperatureSampler()

    var body: some View {
        Group {
            if let snapshot = sampler.snapshot {
                if snapshot.isEmpty {
                    Text(
                        NSLocalizedString(
                            isHackintosh ? "sensors.none" : "temperatures.none",
                            comment: "No sensors"
                        )
                    )
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content(snapshot)
                }
            } else {
                LoadingView()
            }
        }
        // Ends on its own when the tab disappears (the task is cancelled).
        .task(id: isHackintosh) { await sampler.run(isHackintosh: isHackintosh) }
    }

    private func content(_ snapshot: SensorSnapshot) -> some View {
        // Centered when it fits in the window, scrolled otherwise.
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(snapshot.temperatures) { reading in
                        temperatureRow(reading)
                    }
                    if let fan = snapshot.fan {
                        sectionTitle("sensors.cooling")
                        fanRow(fan)
                    }
                    if snapshot.power.cpu != nil || snapshot.power.gpu != nil
                        || snapshot.power.total != nil
                    {
                        sectionTitle("sensors.power")
                        powerRows(snapshot.power)
                    }
                    if sampler.hasHistory {
                        TemperatureHistoryCard(samples: sampler.samples)
                            .padding(.top, 6)
                    }
                }
                .frame(maxWidth: 440)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.never)
        }
        // Keeps the content from scrolling under the title bar, which is
        // transparent in glass windows.
        .clipped()
    }

    // MARK: - Rows

    private func sectionTitle(_ key: String) -> some View {
        Text(NSLocalizedString(key, comment: "Header of a group of sensors"))
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .padding(.top, 6)
    }

    private func temperatureRow(_ reading: TemperatureReading) -> some View {
        SensorRow(
            systemImage: reading.systemImage,
            title: NSLocalizedString(reading.kind.titleKey, comment: "Temperature sensor"),
            detail: reading.detail
                ?? SensorDetails.detail(for: reading.kind, snapshot: appState.overviewData),
            value: String(format: "%.1f °C", reading.celsius),
            color: TemperatureColor.color(for: reading.celsius)
        )
    }

    private func fanRow(_ fan: FanReading) -> some View {
        SensorRow(
            systemImage: "fan.fill",
            title: NSLocalizedString("sensors.fan", comment: "Main fan"),
            value: "\(fan.rpm) " + NSLocalizedString("sensors.unit.rpm", comment: "Revolutions per minute"),
            color: TemperatureColor.color(forFan: fan)
        )
    }

    @ViewBuilder
    private func powerRows(_ power: PowerReading) -> some View {
        if let cpu = power.cpu {
            powerRow(TemperatureSensorKind.cpu.systemImage, TemperatureSensorKind.cpu.titleKey, cpu)
        }
        if let gpu = power.gpu {
            powerRow(TemperatureSensorKind.gpu.systemImage, TemperatureSensorKind.gpu.titleKey, gpu)
        }
        if let total = power.total {
            powerRow(
                "bolt.fill", "sensors.power.total", total,
                detail: power.isTotalASum
                    ? [TemperatureSensorKind.cpu, .gpu]
                        .map { NSLocalizedString($0.titleKey, comment: "CPU or GPU") }
                        .joined(separator: " + ")
                    : nil
            )
        }
    }

    private func powerRow(
        _ systemImage: String, _ titleKey: String, _ watts: Double, detail: String? = nil
    ) -> some View {
        SensorRow(
            systemImage: systemImage,
            title: NSLocalizedString(titleKey, comment: "Power sensor"),
            detail: detail,
            value: String(format: "%.1f ", watts)
                + NSLocalizedString("sensors.unit.watt", comment: "Watts"),
            color: nil
        )
    }
}

// MARK: - Sensor Row

private struct SensorRow: View {
    let systemImage: String
    let title: String
    var detail: String?
    let value: String
    /// Color of the value and its dot, nil when no value is good or bad.
    let color: Color?

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24, height: 24, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundColor(color ?? .secondary)
            Circle()
                .fill(color ?? .accentColor)
                .frame(width: 5, height: 5)
                .padding(.trailing, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .sensorCardBackground(isHovered: isHovered)
        .onHover { isHovered = $0 }
    }
}

extension View {
    /// Background of the sensor rows and of the chart below them.
    func sensorCardBackground(isHovered: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(isHovered ? 0.8 : 0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(isHovered ? 0.12 : 0.06), lineWidth: 1)
        )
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

    /// By the share of the highest speed of the fan.
    static func color(forFan fan: FanReading) -> Color {
        let ratio = Double(fan.rpm) / Double(fan.maxRPM)
        if ratio < 0.6 { return normal }
        if ratio < 0.85 { return warm }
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
