//
//  ViewControllerNetwork.swift
//  About This Hack
//
//  SwiftUI Network tab: details of the active (primary) network connection.
//

import SwiftUI

// MARK: - Network View

struct NetworkView: View {
    /// Starts with the value pre-warmed in HardwareCollector.getAllData(),
    /// then refreshes on a background thread each time the tab appears.
    @State private var info = HCNetwork.shared.getNetworkInfo()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 20) {
                Image(systemName: info.kind.systemImage)
                    .resizable()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
                    .padding(.bottom, 14)

                if info.hasData {
                    specsSection
                } else {
                    Text(NSLocalizedString("network.none", comment: "No active network connection"))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
        }
        // Keep the block slightly above center, clear of the window's bottom edge.
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let fresh = await Task.detached(priority: .userInitiated) {
                HCNetwork.shared.refresh()
            }.value
            if fresh != info {
                info = fresh
            }
        }
    }

    // MARK: - Specs Section

    private var specsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            row("network.spec.type", info.typeName, tooltip: info.serviceName)
            row("network.spec.interface", info.bsdName)
            row("network.spec.controller", info.controller, tooltip: info.controllerIDs)
            row("network.spec.driver", info.driver)
            row("network.spec.ssid", info.ssid)
            row("network.spec.phymode", info.phyMode)
            row("network.spec.channel", info.channel)
            row("network.spec.txrate", info.txRate)
            row("network.spec.media", info.media)
            row("network.spec.ipv4", info.ipv4, tooltip: info.configMethod)
            row("network.spec.router", info.router)
            row("network.spec.dns", info.dns)
            row("network.spec.ipv6", info.ipv6)
            row("network.spec.mac", info.macAddress)
        }
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String, tooltip: String = "") -> some View {
        if !value.isEmpty {
            NetworkSpecRow(label: NSLocalizedString(key, comment: ""), value: value, tooltip: tooltip)
        }
    }
}

// MARK: - Network Spec Row

private struct NetworkSpecRow: View {
    let label: String
    let value: String
    var tooltip: String = ""

    private let labelWidth: CGFloat = 154

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(width: labelWidth, alignment: .trailing)
                .padding(.trailing, 8)
            Text(value)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .frame(minWidth: labelWidth + 8, alignment: .leading)
                .help(tooltip)
        }
        .padding(.trailing, 50)
    }
}
