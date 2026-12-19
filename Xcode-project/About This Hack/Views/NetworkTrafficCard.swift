//
//  NetworkTrafficCard.swift
//  About This Hack
//
//  Traffic section of the Network tab: current download and upload speed and a
//  chart of the last seconds, sampled once per second while the tab is shown.
//  Based on the Network tab of the AboutThisMac project. Also holds the
//  background of the cards of the tab, different in opaque and glass windows.
//

import Charts
import Darwin
import SwiftUI

// MARK: - Traffic Sampler

struct NetworkTrafficSample: Identifiable, Equatable {
    let id: Int
    var download = 0.0
    var upload = 0.0
}

/// Download and upload speed, in bytes per second, of the Ethernet and Wi-Fi
/// interfaces (en*, which include iPhone USB).
@MainActor
final class NetworkTrafficSampler: ObservableObject {
    struct Counters: Equatable {
        var received: UInt64
        var sent: UInt64
    }

    static let sampleCount = 40

    /// Always `sampleCount` samples, so the chart enters from the right instead
    /// of stretching while it fills up.
    @Published private(set) var samples = (0..<sampleCount).map {
        NetworkTrafficSample(id: $0)
    }

    private var lastCounters: [String: Counters] = [:]
    private var lastTime: TimeInterval?

    /// Samples every second until the calling task is cancelled.
    func run() async {
        // After a pause the time since the last sample means nothing.
        lastTime = nil
        while !Task.isCancelled {
            sample()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func sample() {
        let counters = Self.readCounters()
        let now = ProcessInfo.processInfo.systemUptime
        defer {
            lastCounters = counters
            lastTime = now
        }
        guard let lastTime, now > lastTime else { return }

        let delta = Self.delta(from: lastCounters, to: counters)
        let elapsed = now - lastTime
        samples.append(
            NetworkTrafficSample(
                id: (samples.last?.id ?? 0) + 1,
                download: Double(delta.received) / elapsed,
                upload: Double(delta.sent) / elapsed
            )
        )
        samples.removeFirst()
    }

    /// Bytes moved between two readings. An interface that has just appeared, or
    /// whose counters went back (unplugged and plugged again), does not count.
    nonisolated static func delta(
        from old: [String: Counters],
        to new: [String: Counters]
    ) -> Counters {
        var total = Counters(received: 0, sent: 0)
        for (name, counters) in new {
            guard let previous = old[name] else { continue }
            if counters.received > previous.received {
                total.received += counters.received - previous.received
            }
            if counters.sent > previous.sent {
                total.sent += counters.sent - previous.sent
            }
        }
        return total
    }

    /// Bytes received and sent by each en* interface. Read with sysctl because its
    /// counters are 64-bit (the ones of getifaddrs wrap around every 4 GB).
    nonisolated static func readCounters() -> [String: Counters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0,
            length > 0
        else { return [:] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0
        else { return [:] }

        var result: [String: Counters] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(
                    fromByteOffset: offset,
                    as: if_msghdr.self
                )
                let size = Int(header.ifm_msglen)
                guard size > 0 else { break }
                defer { offset += size }

                guard Int32(header.ifm_type) == RTM_IFINFO2,
                    offset + MemoryLayout<if_msghdr2>.size <= length
                else { continue }
                let message = raw.loadUnaligned(
                    fromByteOffset: offset,
                    as: if_msghdr2.self
                )
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(message.ifm_index), &name) != nil
                else { continue }
                let bsdName = String(
                    decoding: name.prefix { $0 != 0 }.map {
                        UInt8(bitPattern: $0)
                    },
                    as: UTF8.self
                )
                guard bsdName.hasPrefix("en") else { continue }
                result[bsdName] = Counters(
                    received: message.ifm_data.ifi_ibytes,
                    sent: message.ifm_data.ifi_obytes
                )
            }
        }
        return result
    }
}

// MARK: - Traffic Card

struct NetworkTrafficCard: View {
    @StateObject private var sampler = NetworkTrafficSampler()

    private static let downloadColor = Color.cyan
    private static let uploadColor = Color.orange

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "network")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(
                    NSLocalizedString(
                        "network.traffic",
                        comment: "Title of the traffic section of the Network tab"
                    )
                )
                .font(.system(size: 13, weight: .semibold))
            }
            speedRow(
                "network.download",
                speed: sampler.samples.last?.download ?? 0,
                color: Self.downloadColor
            )
            chart
            speedRow(
                "network.upload",
                speed: sampler.samples.last?.upload ?? 0,
                color: Self.uploadColor
            )
        }
        .padding(14)
        .networkCardBackground()
        // Ends on its own when the tab disappears (the task is cancelled).
        .task { await sampler.run() }
    }

    private func speedRow(_ key: String, speed: Double, color: Color)
        -> some View
    {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(NSLocalizedString(key, comment: "Download or upload speed"))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
            Spacer()
            Text(Self.format(speed))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Chart

    private var chart: some View {
        let samples = sampler.samples
        let peak = max(samples.map { max($0.download, $0.upload) }.max() ?? 0, 1024)
        return Chart {
            ForEach(samples) { sample in
                marks(sample.id, sample.download, "download", Self.downloadColor)
            }
            ForEach(samples) { sample in
                marks(sample.id, sample.upload, "upload", Self.uploadColor)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXScale(domain: (samples.first?.id ?? 0)...(samples.last?.id ?? 1))
        // Some room below zero and above the peak, so the lines are not cut.
        .chartYScale(domain: -(peak * 0.03)...(peak * 1.15))
        .frame(height: 64)
        .clipped()
        // The two speeds next to it already say what matters.
        .accessibilityHidden(true)
    }

    @ChartContentBuilder
    private func marks(
        _ time: Int,
        _ speed: Double,
        _ series: String,
        _ color: Color
    ) -> some ChartContent {
        AreaMark(
            x: .value("Time", time),
            y: .value("Speed", speed),
            series: .value("Direction", series),
            stacking: .unstacked
        )
        .foregroundStyle(
            LinearGradient(
                colors: [color.opacity(0.22), color.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .interpolationMethod(.monotone)
        LineMark(
            x: .value("Time", time),
            y: .value("Speed", speed),
            series: .value("Direction", series)
        )
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .foregroundStyle(color)
        .interpolationMethod(.monotone)
    }

    // MARK: - Format

    private static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        // "0 bytes" instead of "Zero KB".
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()

    private static func format(_ bytesPerSecond: Double) -> String {
        formatter.string(fromByteCount: Int64(bytesPerSecond))
            + NSLocalizedString("network.per_sec", comment: "Per second: /s")
    }
}

// MARK: - Card Background

extension View {
    /// Background of the traffic section and of the connection rows.
    func networkCardBackground(isHovered: Bool = false) -> some View {
        modifier(OpaqueNetworkCard(isHovered: isHovered))  // opaque window
        //        modifier(GlassNetworkCard(isHovered: isHovered))  // transparent window
    }
}

private let networkCardShape = RoundedRectangle(
    cornerRadius: 10,
    style: .continuous
)

/// Solid card with a hairline border, for opaque windows.
private struct OpaqueNetworkCard: ViewModifier {
    let isHovered: Bool

    func body(content: Content) -> some View {
        content
            .background {
                networkCardShape
                    .fill(Color(NSColor.controlBackgroundColor))
                networkCardShape
                    .fill(Color.primary.opacity(isHovered ? 0.04 : 0))
            }
            .overlay {
                networkCardShape
                    .strokeBorder(
                        Color.primary.opacity(isHovered ? 0.18 : 0.1),
                        lineWidth: 1
                    )
            }
    }
}

/// Translucent card whose border catches the light at the top, for glass windows.
private struct GlassNetworkCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isHovered: Bool

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let fill = (isDark ? 0.07 : 0.35) + (isHovered ? (isDark ? 0.05 : 0.2) : 0)
        content
            .background {
                networkCardShape
                    .fill(Color.white.opacity(fill))
                    .shadow(
                        color: .black.opacity(isDark ? 0.25 : 0.1),
                        radius: 6,
                        y: 2
                    )
            }
            .overlay {
                networkCardShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(isDark ? 0.35 : 0.9),
                                .white.opacity(isDark ? 0.08 : 0.3),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
    }
}
