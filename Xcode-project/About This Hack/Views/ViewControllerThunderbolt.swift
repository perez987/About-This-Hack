//
//  ViewControllerThunderbolt.swift
//  About This Hack
//
//  SwiftUI Thunderbolt tab: one card per Thunderbolt / USB4 bus (with or
//  without devices), then one card per connected device (docks, displays,
//  audio interfaces, disk enclosures... daisy-chained ones included), in the
//  same carousel as the Displays, Storage and Network tabs. Data from
//  system_profiler SPThunderboltDataType (ThunderboltBusInspector).
//

import SwiftUI

// MARK: - Thunderbolt View

struct ThunderboltView: View {
    /// Starts with the buses pre-warmed in the background at launch (nil while
    /// that first collection is still running), then refreshes on a
    /// background thread each time the tab appears.
    @State private var buses: [ThunderboltBusItem]? = ThunderboltStore.shared.cachedBuses()

    var body: some View {
        Group {
            if let buses {
                content(ThunderboltCardItem.cards(for: buses))
            } else {
                LoadingView()
            }
        }
        .task {
            let fresh = await Task.detached(priority: .userInitiated) {
                ThunderboltStore.shared.refresh()
            }.value
            if fresh != buses {
                buses = fresh
            }
        }
    }

    @ViewBuilder
    private func content(_ cards: [ThunderboltCardItem]) -> some View {
        VStack(spacing: 0) {
            Spacer()
            if cards.isEmpty {
                VStack(spacing: 20) {
                    ThunderboltIcon(card: nil)
                        .padding(.bottom, 14)
                    Text(NSLocalizedString("thunderbolt.none", comment: "No Thunderbolt bus"))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            } else {
                // Chevrons, dots and swipe only appear with two or more cards.
                PagedCarousel(items: cards, pageWidth: 400) { card in
                    ThunderboltCard(card: card)
                }
            }
            Spacer()
        }
        // Keep the block slightly above center, clear of the window's bottom edge.
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Card Model

enum ThunderboltCardItem: Identifiable, Hashable {
    case bus(ThunderboltBusItem)
    case device(ThunderboltDeviceItem, bus: ThunderboltBusItem)

    var id: String {
        switch self {
        case let .bus(bus): bus.id
        case let .device(device, _): device.id
        }
    }

    /// Buses first, in bus order, then the devices of every bus.
    static func cards(for buses: [ThunderboltBusItem]) -> [ThunderboltCardItem] {
        buses.map { .bus($0) }
            + buses.flatMap { bus in bus.devices.map { .device($0, bus: bus) } }
    }
}

// MARK: - Icon

private struct ThunderboltIcon: View {
    /// nil: the empty-tab placeholder (Thunderbolt logo).
    let card: ThunderboltCardItem?

    var body: some View {
        Group {
            switch card {
            case let .device(device, _) where device.isStorage:
                // Thunderbolt disk enclosure: the Storage tab icon.
                Image("externalThunderbolt")
                    .resizable()
            case let .device(device, _):
                Image(systemName: device.guessedSymbol ?? "bolt.horizontal.circle")
                    .resizable()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
            case .bus, nil:
                Image("logoThunderbolt")
                    .resizable()
            }
        }
        .aspectRatio(contentMode: .fit)
        .frame(width: 84, height: 84)
        .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Card

private struct ThunderboltCard: View {
    let card: ThunderboltCardItem

    var body: some View {
        VStack(spacing: 0) {
            ThunderboltIcon(card: card)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 14)

            Text(subtitle)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    ThunderboltSpecRow(label: row.label, value: row.value)
                }
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch card {
        case let .bus(bus): bus.name
        case let .device(device, _): device.name
        }
    }

    /// Bus: what hangs from it. Device: "Thunderbolt device".
    private var subtitle: String {
        switch card {
        case let .bus(bus): Self.devicesSummary(bus)
        case .device: NSLocalizedString("thunderbolt.device", comment: "Thunderbolt device badge")
        }
    }

    private var rows: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            rows.append((NSLocalizedString(key, comment: ""), value))
        }
        switch card {
        case let .bus(bus) where bus.isPCIeTunnelOnly:
            // Controller without a macOS bus: what each port tunnels, no speeds.
            add("thunderbolt.type", bus.kind)
            add("thunderbolt.status", NSLocalizedString(
                "thunderbolt.pcie_tunnel_only", value: "PCIe tunnel only, no macOS bus", comment: "Thunderbolt controller macOS has no bus for"
            ))
            for receptacle in bus.receptacles {
                rows.append((
                    String(
                        format: NSLocalizedString("thunderbolt.port_number", value: "Port %@", comment: "Thunderbolt receptacle row label"),
                        receptacle.id
                    ),
                    bus.devices.first { $0.port == receptacle.id }?.name
                        ?? NSLocalizedString("thunderbolt.port_empty", value: "Empty", comment: "Thunderbolt port with nothing connected")
                ))
            }
            add("thunderbolt.vendor", bus.vendor)
        case let .bus(bus):
            add("thunderbolt.type", bus.kind)
            if bus.receptacles.count > 1 {
                // One row per receptacle: its link speed with a device, its maximum without.
                for receptacle in bus.receptacles {
                    rows.append((
                        String(
                            format: NSLocalizedString("thunderbolt.port_number", value: "Port %@", comment: "Thunderbolt receptacle row label"),
                            receptacle.id
                        ),
                        receptacle.localizedSpeed ?? "—"
                    ))
                }
            } else {
                add("thunderbolt.port", bus.port)
                add("thunderbolt.speed", bus.localizedSpeed)
            }
            add("thunderbolt.vendor", bus.vendor)
            add("thunderbolt.firmware", bus.firmware)
            if bus.devices.isEmpty {
                add("thunderbolt.devices", Self.devicesSummary(bus))
            } else {
                for (index, device) in bus.devices.enumerated() {
                    rows.append((
                        index == 0 ? NSLocalizedString("thunderbolt.devices", comment: "") : "",
                        device.name
                    ))
                }
            }
        case let .device(device, bus):
            add("thunderbolt.vendor", device.vendor)
            add("thunderbolt.chip", device.chip)
            add(bus.isPCIeTunnelOnly ? "thunderbolt.controller" : "thunderbolt.bus", bus.name)
            add("thunderbolt.port", device.port)
            add("thunderbolt.connected_to", device.upstreamDevice)
            add("thunderbolt.speed", device.localizedSpeed)
            add("thunderbolt.firmware", device.firmware)
        }
        return rows
    }

    private static func devicesSummary(_ bus: ThunderboltBusItem) -> String {
        switch bus.devices.count {
        case 0:
            NSLocalizedString("thunderbolt.no_devices", value: "No devices connected", comment: "")
        case 1:
            bus.devices[0].name
        default:
            String(
                format: NSLocalizedString("thunderbolt.devices_count", value: "%d devices connected", comment: ""),
                bus.devices.count
            )
        }
    }
}

// MARK: - Spec Row

private struct ThunderboltSpecRow: View {
    /// Label column inside a 400-pt carousel page, as in the Network tab.
    private static let labelWidth: CGFloat = 180

    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(width: Self.labelWidth, alignment: .trailing)
                .padding(.trailing, 8)
            Text(value)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 400 - Self.labelWidth - 8, alignment: .leading)
        }
    }
}
