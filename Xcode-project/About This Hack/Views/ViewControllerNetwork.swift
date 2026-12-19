//
//  ViewControllerNetwork.swift
//  About This Hack
//
//  SwiftUI Network tab: the network traffic and, below it, one row per network
//  connection, as in System Settings. Active rows (primary first) expand to show
//  their details; inactive ones are greyed out. Design based on the Network tab
//  of the AboutThisMac project.
//

import SwiftUI

// MARK: - Network View

struct NetworkView: View {
    /// Starts with the value pre-warmed in the background when the app launches
    /// (nil while that first collection is still running), then refreshes on a
    /// background thread when the tab appears and when the network changes.
    @State private var connections: [NetworkInfo]? = HCNetwork.shared.cachedNetworkInfo()
    @State private var expandedID: String?

    var body: some View {
        Group {
            if let connections {
                content(connections)
            } else {
                LoadingView()
            }
        }
        .task {
            // Observed from before the first reading, so no change is missed.
            let changes = NetworkChanges.stream()
            await reload()
            for await _ in changes {
                // Changes come in bursts (link, address, router…).
                try? await Task.sleep(nanoseconds: 500_000_000)
                await reload()
            }
        }
    }

    private func reload() async {
        let fresh = await Task.detached(priority: .userInitiated) {
            HCNetwork.shared.refresh()
        }.value
        if fresh != connections {
            connections = fresh
        }
    }

    private func content(_ connections: [NetworkInfo]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    NetworkTrafficCard()
                    if connections.isEmpty {
                        Text(
                            NSLocalizedString(
                                "network.none",
                                comment: "No active network connection"
                            )
                        )
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .padding(.top, 20)
                    }
                    ForEach(connections) { info in
                        NetworkRow(
                            info: info,
                            isExpanded: info.isActive && expandedID == info.id,
                            showsPrimaryBadge: connections.filter(\.isActive)
                                .count > 1,
                            onToggle: { toggle(info, proxy: proxy) }
                        )
                        .id(info.id)
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            // With scroll bars always visible, the cards would get narrower each
            // time a row expands.
            .scrollIndicators(.never)
            // Keeps the content from scrolling under the title bar, which is
            // transparent in glass windows.
            .padding(.top, 1)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One row expanded at a time, scrolled into view when it does not fit.
    private func toggle(_ info: NetworkInfo, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedID = expandedID == info.id ? nil : info.id
        }
        guard expandedID == info.id else { return }
        Task {
            // Once the row has its final height.
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(info.id)
            }
        }
    }
}

// MARK: - Network Row

private struct NetworkRow: View {
    let info: NetworkInfo
    let isExpanded: Bool
    /// "Primary connection" at the right, only when there is more than one active.
    let showsPrimaryBadge: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if info.isActive {
                Button(action: onToggle) { header }
                    .buttonStyle(.plain)
                if isExpanded {
                    Divider()
                        .opacity(0.5)
                        .padding(.horizontal, 12)
                    NetworkDetails(info: info)
                        .padding(.vertical, 10)
                        .transition(.opacity)
                }
            } else {
                header
                    .opacity(0.5)
                    .accessibilityElement(children: .combine)
            }
        }
        .clipped()
        .networkCardBackground(isHovered: isHovered)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering && info.isActive
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: info.kind.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(info.isActive ? .accentColor : .secondary)
                .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                // Service name as in System Settings ("Ethernet 2", "iPhone USB"...),
                // to tell apart two connections of the same type.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(info.serviceName)
                        .font(.system(size: 13, weight: .medium))
                    if !info.bsdName.isEmpty {
                        Text("(\(info.bsdName))")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(info.isActive ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(
                        NSLocalizedString(
                            info.isActive
                                ? "network.connected" : "network.not_connected",
                            comment: "Status of a network connection"
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 8)

            if showsPrimaryBadge && info.isPrimary {
                Text(
                    NSLocalizedString(
                        "network.primary",
                        comment: "Badge of the connection macOS routes traffic through"
                    )
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            if info.isActive {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Network Details

/// Details of an active connection, aligned with its name.
private struct NetworkDetails: View {
    let info: NetworkInfo
    @State private var isMACHidden = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("network.spec.type", info.typeName)
            row("network.spec.interface", info.bsdName)
            row("network.spec.controller", info.controller)
            row("network.spec.driver", info.driver)
            row("network.spec.ssid", info.ssid)
            row("network.spec.phymode", info.phyMode)
            row("network.spec.channel", info.channel)
            row("network.spec.txrate", info.txRate)
            row("network.spec.media", info.media)
            row("network.spec.ipv4", info.ipv4)
            row("network.spec.router", info.router)
            //            row("network.spec.dns", info.dns)
            //            row("network.spec.ipv6", info.ipv6)
            if !info.macAddress.isEmpty {
                macRow
            }
        }
        .font(.system(size: 12))
        .padding(.leading, 48)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                label(key)
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Hidden by default, as the serial number in Overview.
    private var macRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            label("network.spec.mac")
            if isMACHidden {
                Text(String(repeating: "•", count: 11))
            } else {
                Text(info.macAddress)
                    .textSelection(.enabled)
            }
            Button(action: { isMACHidden.toggle() }) {
                Image(systemName: isMACHidden ? "eye.slash" : "eye")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func label(_ key: String) -> some View {
        Text(NSLocalizedString(key, comment: "Network connection detail"))
            .foregroundColor(.secondary)
            .frame(width: 170, alignment: .leading)
    }
}

// MARK: - MAC Address Row

/// MAC address, hidden by default with a show/hide toggle (same style as the
/// Serial Number row in Overview). Used by the Bluetooth tab.
struct MACAddressRow: View {
    var labelKey = "network.spec.mac"
    let value: String
    var labelWidth: CGFloat = 154
    var trailingPadding: CGFloat = 50
    @State private var isHidden = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(
                NSLocalizedString(labelKey, comment: "MAC address label")
            )
            .font(.system(size: 13))
            .foregroundColor(.secondary)
            .frame(width: labelWidth, alignment: .trailing)
            .padding(.trailing, 8)

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if isHidden {
                    Text(String(repeating: "•", count: 11))
                        .font(.system(size: 13))
                } else {
                    Text(value)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                }

                Button(action: { isHidden.toggle() }) {
                    Image(systemName: isHidden ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 6)
            }
            .frame(minWidth: labelWidth + 8, alignment: .leading)
        }
        .padding(.trailing, trailingPadding)
    }
}
