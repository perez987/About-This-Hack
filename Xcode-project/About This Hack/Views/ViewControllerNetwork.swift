//
//  ViewControllerNetwork.swift
//  About This Hack
//
//  SwiftUI Network tab: one card per active network connection (primary first),
//  in the same carousel as the Displays and Storage tabs.
//

import SwiftUI

// MARK: - Network View

struct NetworkView: View {
    /// Starts with the value pre-warmed in the background when the app launches
    /// (nil while that first collection is still running), then refreshes on a
    /// background thread each time the tab appears.
    @State private var connections: [NetworkInfo]? = HCNetwork.shared.cachedNetworkInfo()

    var body: some View {
        Group {
            if let connections {
                content(connections)
            } else {
                LoadingView()
            }
        }
        .task {
            let fresh = await Task.detached(priority: .userInitiated) {
                HCNetwork.shared.refresh()
            }.value
            if fresh != connections {
                connections = fresh
            }
        }
    }

    @ViewBuilder
    private func content(_ connections: [NetworkInfo]) -> some View {
        VStack(spacing: 0) {
            Spacer()
            if connections.isEmpty {
                VStack(spacing: 20) {
                    NetworkIcon(kind: .other)
                        .padding(.bottom, 14)
                    Text(
                        NSLocalizedString(
                            "network.none",
                            comment: "No active network connection"
                        )
                    )
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                }
            } else {
                // Chevrons, dots and swipe only appear with two or more connections.
                PagedCarousel(items: connections, pageWidth: 400) { info in
                    NetworkCard(
                        info: info,
                        showsPrimaryBadge: connections.count > 1
                    )
                }
            }
            Spacer()
        }
        // Keep the block slightly above center, clear of the window's bottom edge.
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Network Icon

private struct NetworkIcon: View {
    let kind: NetworkKind

    var body: some View {
        Image(systemName: kind.systemImage)
            .resizable()
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.accentColor)
            .aspectRatio(contentMode: .fit)
            .frame(width: 84, height: 84)
            .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Network Card

private struct NetworkCard: View {
    let info: NetworkInfo
    /// "Primary" under the service name, only when there is more than one card.
    let showsPrimaryBadge: Bool

    var body: some View {
        VStack(spacing: 0) {
            NetworkIcon(kind: info.kind)

            // Service name as in System Settings ("Ethernet 2", "iPhone USB"...),
            // to tell apart two connections of the same type.
            Text(info.serviceName)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 14)

            Text(
                NSLocalizedString(
                    "network.primary",
                    comment: "Badge of the connection macOS routes traffic through"
                )
            )
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.secondary)
            .padding(.top, 3)
            // Space kept on every card so the specs start at the same height.
            .opacity(isPrimaryBadgeVisible ? 1 : 0)
            .accessibilityHidden(!isPrimaryBadgeVisible)

            specsSection
                .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
    }

    private var isPrimaryBadgeVisible: Bool {
        showsPrimaryBadge && info.isPrimary
    }

    // MARK: - Specs Section

    private var specsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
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
                MACAddressRow(
                    value: info.macAddress,
                    labelWidth: NetworkSpecRow.cardLabelWidth,
                    trailingPadding: 0
                )
            }
        }
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String) -> some View {
        if !value.isEmpty {
            NetworkSpecRow(
                label: NSLocalizedString(key, comment: ""),
                value: value
            )
        }
    }
}

// MARK: - Network Spec Row

private struct NetworkSpecRow: View {
    /// Label column inside a 400-pt carousel page: wide enough to put the
    /// label/value split near the card center, since values are usually short.
    static let cardLabelWidth: CGFloat = 180

    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(width: Self.cardLabelWidth, alignment: .trailing)
                .padding(.trailing, 8)
            Text(value)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 400 - Self.cardLabelWidth - 8, alignment: .leading)
        }
    }
}

// MARK: - MAC Address Row

/// MAC address, hidden by default with a show/hide toggle (same style as the
/// Serial Number row in Overview).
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
