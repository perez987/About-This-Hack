//
//  TemperatureHistoryCard.swift
//  About This Hack
//
//  Chart of the CPU and GPU temperatures of the last two minutes, below the
//  sensors of the Temperatures tab (Sensors on Hackintoshes), and the sampler
//  that reads the sensors while the tab is shown. Based on the history chart
//  of the upstream AboutThisMac project.
//

import Charts
import SwiftUI

// MARK: - Sampler

struct TemperatureSample: Identifiable, Equatable {
    let id: Int
    var cpu: Double?
    var gpu: Double?
}

@MainActor
final class TemperatureSampler: ObservableObject {
    nonisolated static let sampleCount = 60
    nonisolated static let interval: TimeInterval = 2

    /// Nil until the first reading.
    @Published private(set) var snapshot: SensorSnapshot?
    /// Always `sampleCount` samples, empty at first, so the lines enter from the
    /// right instead of stretching while the chart fills up.
    @Published private(set) var samples = (0..<sampleCount).map {
        TemperatureSample(id: $0)
    }

    var hasHistory: Bool {
        samples.contains { $0.cpu != nil || $0.gpu != nil }
    }

    /// Reads the sensors, off the main thread, until the calling task is cancelled.
    func run(isHackintosh: Bool) async {
        while !Task.isCancelled {
            let fresh = await Task.detached(priority: .userInitiated) {
                isHackintosh
                    ? HCTemperatures.readHackintosh()
                    : SensorSnapshot(temperatures: HCTemperatures.read())
            }.value
            guard !Task.isCancelled else { return }
            add(fresh)
            try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
        }
    }

    func add(_ reading: SensorSnapshot) {
        var fresh = reading
        fresh.power = reading.power.filled(from: snapshot?.power)
        if fresh != snapshot {
            snapshot = fresh
        }
        var updated = samples
        updated.append(
            TemperatureSample(
                id: (samples.last?.id ?? 0) + 1,
                cpu: fresh.celsius(.cpu),
                gpu: fresh.celsius(.gpu)
            )
        )
        updated.removeFirst()
        samples = updated
    }
}

// MARK: - History Card

struct TemperatureHistoryCard: View {
    let samples: [TemperatureSample]

    @State private var hoveredSampleID: Int?

    private struct Series: Identifiable {
        let kind: TemperatureSensorKind
        let value: KeyPath<TemperatureSample, Double?>
        let color: Color

        var id: String { kind.rawValue }
        var title: String {
            NSLocalizedString(kind.titleKey, comment: "CPU or GPU")
        }
    }

    private static let degrees = 10.0...105.0

    /// The sensors with at least one value.
    private var series: [Series] {
        [
            Series(kind: .cpu, value: \.cpu, color: .orange),
            Series(kind: .gpu, value: \.gpu, color: .cyan),
        ].filter { series in
            samples.contains { $0[keyPath: series.value] != nil }
        }
    }

    /// The sample under the pointer, nil once it has left the chart or before
    /// the first reading.
    private var hoveredSample: TemperatureSample? {
        samples.first { $0.id == hoveredSampleID && ($0.cpu != nil || $0.gpu != nil) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(
                    NSLocalizedString(
                        "temperatures.history",
                        comment: "Title of the temperature chart"
                    )
                )
                .font(.system(size: 13, weight: .semibold))
                Spacer()
                legend
            }
            chart
        }
        .padding(14)
        .sensorCardBackground()
    }

    /// Names of the lines, with their values while the pointer is on the chart.
    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(series) { series in
                HStack(spacing: 5) {
                    Circle()
                        .fill(series.color)
                        .frame(width: 7, height: 7)
                    Text(series.title)
                    if let celsius = hoveredSample?[keyPath: series.value] {
                        Text(String(format: "%.1f °C", celsius))
                            .monospacedDigit()
                            .foregroundColor(.primary)
                    }
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.secondary)
    }

    // MARK: - Chart

    private var chart: some View {
        Chart {
            ForEach(series) { series in
                ForEach(samples) { sample in
                    if let celsius = sample[keyPath: series.value] {
                        marks(sample.id, celsius, series)
                    }
                }
            }
            if let sample = hoveredSample {
                RuleMark(x: .value("Time", sample.id))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                ForEach(series) { series in
                    if let celsius = sample[keyPath: series.value] {
                        PointMark(
                            x: .value("Time", sample.id),
                            y: .value("Temperature", celsius)
                        )
                        .foregroundStyle(series.color)
                    }
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [20, 40, 60, 80, 100]) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: (samples.first?.id ?? 0)...(samples.last?.id ?? 1))
        .chartYScale(domain: Self.degrees)
        .chartPlotStyle { $0.clipped() }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case let .active(location):
                            let x = location.x - geometry[proxy.plotAreaFrame].minX
                            hoveredSampleID = proxy.value(atX: x, as: Double.self)
                                .map { Int($0.rounded()) }
                        case .ended:
                            hoveredSampleID = nil
                        }
                    }
            }
        }
        .frame(height: 120)
        // The rows above already say the current values.
        .accessibilityHidden(true)
    }

    @ChartContentBuilder
    private func marks(_ time: Int, _ celsius: Double, _ series: Series) -> some ChartContent {
        AreaMark(
            x: .value("Time", time),
            yStart: .value("Baseline", Self.degrees.lowerBound),
            yEnd: .value("Temperature", celsius),
            series: .value("Sensor", series.id)
        )
        .foregroundStyle(
            LinearGradient(
                colors: [series.color.opacity(0.16), series.color.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .interpolationMethod(.monotone)
        LineMark(
            x: .value("Time", time),
            y: .value("Temperature", celsius),
            series: .value("Sensor", series.id)
        )
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .foregroundStyle(series.color)
        .interpolationMethod(.monotone)
    }
}
