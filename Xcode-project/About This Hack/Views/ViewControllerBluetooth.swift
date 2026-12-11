//
//  ViewControllerBluetooth.swift
//  About This Hack
//
//  SwiftUI Bluetooth tab: details of the Bluetooth controller.
//

import SwiftUI

// MARK: - Bluetooth View

struct BluetoothView: View {
    @EnvironmentObject private var appState: AppState

    /// Starts with the value pre-warmed in the background when the app launches
    /// (nil while that first collection is still running), then refreshes on a
    /// background thread each time the tab appears.
    @State private var info: BluetoothInfo? = HCBluetooth.shared
        .cachedBluetoothInfo()

    private let labelWidth: CGFloat = 154
    @State private var isChangingPower = false
    @State private var isRestartingDaemon = false

    var body: some View {
        Group {
            if let info {
                content(info)
            } else {
                LoadingView()
            }
        }
        .task {
            let fresh = await Task.detached(priority: .userInitiated) {
                HCBluetooth.shared.refresh()
            }.value
            if fresh != info {
                info = fresh
            }
        }
    }

    private func content(_ info: BluetoothInfo) -> some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 20) {
                BluetoothBadge()
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
                    .padding(.bottom, 14)

                if info.hasData {
                    specsSection(info)
                    controls(info)
                        .padding(.top, 18)
                } else {
                    Text(
                        NSLocalizedString(
                            "bluetooth.none",
                            comment: "No Bluetooth controller"
                        )
                    )
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                }
            }
            Spacer()
        }
        // Keep the block slightly above center, clear of the window's bottom edge.
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Specs Section

    private func specsSection(_ info: BluetoothInfo) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            row("bluetooth.spec.state", stateText(info.isOn))
            row(
                "bluetooth.spec.chipset",
                chipsetText(info.chipset),
                tooltip: info.services
            )
            row("bluetooth.spec.firmware", info.firmware)
            row("bluetooth.spec.vendor", info.vendor)
            row("bluetooth.spec.transport", transportText(info))
            row("bluetooth.spec.driver", info.driver)
            if !info.macAddress.isEmpty {
                MACAddressRow(
                    labelKey: "bluetooth.spec.mac",
                    value: info.macAddress
                )
            }
        }
    }

    // MARK: - Controls

    /// Power switch, bluetoothd restart and Bluetooth Settings shortcut.
    private func controls(_ info: BluetoothInfo) -> some View {
        HStack(spacing: 18) {
            if info.isOn != nil {
                Toggle(isOn: Binding(
                    get: { info.isOn ?? false },
                    set: { setPower($0) }
                )) {
                    Text(NSLocalizedString("bluetooth.title", value: "Bluetooth", comment: ""))
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isChangingPower)
                .help(NSLocalizedString("bluetooth.power_help", value: "Turn Bluetooth on or off", comment: ""))
            }

            Button {
                restartDaemon()
            } label: {
                HStack(spacing: 5) {
                    if isRestartingDaemon {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(NSLocalizedString("bluetooth.restart_service", value: "Restart Service", comment: ""))
                }
            }
            .controlSize(.small)
            .disabled(isRestartingDaemon)
            .help(NSLocalizedString("bluetooth.restart_service_help", value: "Restarts bluetoothd (requires an administrator password)", comment: ""))

            Button {
                BluetoothControls.openSettings()
            } label: {
                Label(NSLocalizedString("bluetooth.open_settings", value: "Bluetooth Settings", comment: ""), systemImage: "gear")
            }
            .controlSize(.small)
        }
    }

    private func setPower(_ on: Bool) {
        guard !isChangingPower else { return }
        isChangingPower = true
        info?.isOn = on
        Task {
            info = await Task.detached(priority: .userInitiated) {
                _ = BluetoothControls.setPower(on)
                for _ in 0..<15 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if BluetoothControls.powerState() == on { break }
                }
                return HCBluetooth.shared.refresh()
            }.value
            isChangingPower = false
        }
    }

    private func restartDaemon() {
        guard !isRestartingDaemon else { return }
        isRestartingDaemon = true
        Task {
            let restarted = await Task.detached(priority: .userInitiated) {
                BluetoothControls.restartDaemon()
            }.value
            if restarted {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                info = await Task.detached(priority: .userInitiated) {
                    HCBluetooth.shared.refresh()
                }.value
            }
            isRestartingDaemon = false
        }
    }

    private func stateText(_ isOn: Bool?) -> String {
        switch isOn {
        case true?: NSLocalizedString("bluetooth.state.on", comment: "On")
        case false?: NSLocalizedString("bluetooth.state.off", comment: "Off")
        case nil: ""
        }
    }

    /// "USB (HS07 port)" on Hackintoshes, where knowing the motherboard port the
    /// Bluetooth device uses helps with USB port mapping; the plain transport elsewhere.
    private func transportText(_ info: BluetoothInfo) -> String {
        guard !info.usbPort.isEmpty, appState.isHackintoshEarly else {
            return info.transport
        }
        return String(
            format: NSLocalizedString(
                "bluetooth.transport.usbPort",
                comment: "Transport with USB port name"
            ),
            info.transport,
            info.usbPort
        )
    }

    /// Controllers run by community kexts report "THIRD_PARTY_DONGLE" as chipset.
    private func chipsetText(_ chipset: String) -> String {
        chipset.caseInsensitiveCompare("THIRD_PARTY_DONGLE") == .orderedSame
            ? NSLocalizedString(
                "bluetooth.chipset.thirdParty",
                comment: "Chipset of a non-native controller"
            )
            : chipset
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String, tooltip: String = "")
        -> some View
    {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(NSLocalizedString(key, comment: ""))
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
}

// MARK: - Bluetooth Symbol

/// The Bluetooth rune drawn as a path (there is no public SF Symbol for it).
/// Designed for a frame about 0.6 times as wide as it is tall; stroke it.
struct BluetoothRune: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + x * rect.width,
                y: rect.minY + y * rect.height
            )
        }
        var path = Path()
        path.move(to: point(0, 0.25))
        path.addLine(to: point(1, 0.75))
        path.addLine(to: point(0.5, 1))
        path.addLine(to: point(0.5, 0))
        path.addLine(to: point(1, 0.25))
        path.addLine(to: point(0, 0.75))
        return path
    }
}

/// Sidebar icon: the rune at the size of the other sidebar SF Symbols.
struct BluetoothSidebarIcon: View {
    var body: some View {
        BluetoothRune()
            .stroke(
                style: StrokeStyle(
                    lineWidth: 1.3,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: 7.5, height: 13)
            .frame(width: 16, height: 16)
    }
}

/// Large tab icon: the rune on a tinted capsule, in the style of the
/// hierarchical SF Symbols used by the other tabs.
private struct BluetoothBadge: View {
    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            ZStack {
                Capsule()
                    .fill(Color.accentColor.opacity(0.25))
                    .frame(width: height * 0.66, height: height)
                BluetoothRune()
                    .stroke(
                        Color.accentColor,
                        style: StrokeStyle(
                            lineWidth: height * 0.07,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: height * 0.3, height: height * 0.56)
            }
            .frame(width: geo.size.width, height: height)
        }
    }
}
