//
//  ViewControllerBluetooth.swift
//  About This Hack
//
//  SwiftUI Bluetooth tab, in the style of the Network tab: first the card of the
//  Bluetooth controller, with its power switch and the restart and settings
//  buttons, then one small card per connected device. Cards expand with their
//  chevron; the controller starts expanded. Followed while the tab is shown:
//  devices that connect or disconnect come and go by themselves, and a refresh
//  button reads them again at once.
//

import SwiftUI

// MARK: - Bluetooth View

struct BluetoothView: View {
    /// Starts with the value pre-warmed in the background when the app launches
    /// (nil while that first collection is still running), then read again on a
    /// background thread every few seconds while the tab is shown.
    @State private var info: BluetoothInfo? = HCBluetooth.shared
        .cachedBluetoothInfo()
    /// The controller starts expanded each time the tab is shown, the devices
    /// collapsed.
    @State private var isControllerExpanded = true
    @State private var expandedID: String?
    @State private var isRefreshing = false
    @State private var isChangingPower = false
    @State private var isRestartingDaemon = false

    private static let controllerID = "controller"

    var body: some View {
        Group {
            if let info {
                content(info)
            } else {
                LoadingView()
            }
        }
        // Polled: the report takes well under 0.1 s and covers every kind of device,
        // while the IOBluetooth notifications ask for the Bluetooth permission.
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func reload() async {
        guard !isChangingPower, !isRestartingDaemon else { return }
        let fresh = await Self.collect()
        // A reading started before the switch was clicked is out of date.
        guard !Task.isCancelled, !isChangingPower, !isRestartingDaemon else {
            return
        }
        show(fresh)
    }

    private static func collect() async -> BluetoothInfo {
        await Task.detached(priority: .userInitiated) {
            HCBluetooth.shared.refresh()
        }.value
    }

    /// Animates the devices that come and go.
    private func show(_ fresh: BluetoothInfo) {
        guard fresh != info else { return }
        guard let old = info, old.devices.map(\.id) != fresh.devices.map(\.id)
        else {
            info = fresh
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            info = fresh
            if let expandedID,
                !fresh.devices.contains(where: { $0.id == expandedID })
            {
                self.expandedID = nil
            }
        }
    }

    private func content(_ info: BluetoothInfo) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    if info.hasData {
                        BluetoothControllerCard(
                            info: info,
                            isExpanded: isControllerExpanded,
                            isChangingPower: isChangingPower,
                            isRestartingDaemon: isRestartingDaemon,
                            onToggle: { toggleController(proxy: proxy) },
                            onSetPower: setPower,
                            onRestart: restartDaemon
                        )
                        .id(Self.controllerID)
                    } else {
                        message("bluetooth.none")
                            .padding(.top, 20)
                    }

                    if info.hasData && info.isOn != false {
                        devicesHeader
                            .padding(.horizontal, 12)
                            .padding(.top, 8)

                        if info.devices.isEmpty {
                            message("bluetooth.devices.none")
                                .padding(.top, 6)
                        }
                        ForEach(info.devices) { device in
                            BluetoothDeviceRow(
                                device: device,
                                isExpanded: expandedID == device.id,
                                onToggle: { toggle(device.id, proxy: proxy) }
                            )
                            .id(device.id)
                            .transition(.opacity)
                        }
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

    private var devicesHeader: some View {
        HStack(spacing: 8) {
            Text(
                NSLocalizedString(
                    "bluetooth.devices",
                    comment: "Header of the connected devices"
                )
            )
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)

            Spacer(minLength: 8)

            Button(action: refreshDevices) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .opacity(isRefreshing ? 0 : 1)
                    .overlay {
                        if isRefreshing { ProgressView().controlSize(.mini) }
                    }
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isRefreshing || isChangingPower || isRestartingDaemon)
            .help(refreshTitle)
            .accessibilityLabel(refreshTitle)
        }
    }

    private var refreshTitle: String {
        NSLocalizedString("bluetooth.refresh", comment: "Refresh button of the device list")
    }

    private func message(_ key: String) -> some View {
        Text(NSLocalizedString(key, comment: "Nothing to show in the Bluetooth tab"))
            .font(.system(size: 13))
            .foregroundColor(.secondary)
    }

    /// Independent of the devices: opening one does not collapse the controller.
    private func toggleController(proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.2)) {
            isControllerExpanded.toggle()
        }
        if isControllerExpanded { scroll(to: Self.controllerID, proxy: proxy) }
    }

    /// One device expanded at a time, scrolled into view when it does not fit.
    private func toggle(_ id: String, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedID = expandedID == id ? nil : id
        }
        if expandedID == id { scroll(to: id, proxy: proxy) }
    }

    private func scroll(to id: String, proxy: ScrollViewProxy) {
        Task {
            // Once the card has its final height.
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(id)
            }
        }
    }

    // MARK: - Controls

    /// The reading takes under 0.1 s: the spinner is kept long enough to be seen.
    private func refreshDevices() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await reload()
            try? await Task.sleep(nanoseconds: 500_000_000)
            isRefreshing = false
        }
    }

    private func setPower(_ on: Bool) {
        guard !isChangingPower else { return }
        isChangingPower = true
        info?.isOn = on
        Task {
            let fresh = await Task.detached(priority: .userInitiated) {
                _ = BluetoothControls.setPower(on)
                for _ in 0..<15 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if BluetoothControls.powerState() == on { break }
                }
                return HCBluetooth.shared.refresh()
            }.value
            show(fresh)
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
                show(await Self.collect())
            }
            isRestartingDaemon = false
        }
    }
}

// MARK: - Controller Card

/// The controller that gives Bluetooth to the Mac: name and state, power switch
/// and chevron; its details when expanded; the buttons always at the bottom.
private struct BluetoothControllerCard: View {
    @EnvironmentObject private var appState: AppState

    let info: BluetoothInfo
    let isExpanded: Bool
    let isChangingPower: Bool
    let isRestartingDaemon: Bool
    let onToggle: () -> Void
    let onSetPower: (Bool) -> Void
    let onRestart: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                divider
                details
                    .padding(.vertical, 10)
                    .transition(.opacity)
            }
            divider
            buttons
        }
        .clipped()
        .networkCardBackground(isHovered: isHovered)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }

    private var divider: some View {
        Divider()
            .opacity(0.5)
            .padding(.horizontal, 12)
    }

    /// The switch sits between two buttons that expand the card, not inside one:
    /// a control nested in a button does not get its clicks reliably.
    private var header: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: onToggle) {
                HStack(alignment: .center, spacing: 12) {
                    BluetoothCardIcon(
                        color: info.isOn == false ? .secondary : .accentColor
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            NSLocalizedString(
                                "bluetooth.controller",
                                comment: "Title of the controller card"
                            )
                        )
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        status
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let isOn = info.isOn {
                Toggle(
                    "Bluetooth",
                    isOn: Binding(get: { isOn }, set: { onSetPower($0) })
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isChangingPower || isRestartingDaemon)
                .help(NSLocalizedString("bluetooth.power_help", comment: "Power switch tooltip"))
            }

            Button(action: onToggle) {
                CardChevron(isExpanded: isExpanded)
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Green dot and "On · BCM_4388C2", as the status of a network connection.
    private var status: some View {
        HStack(spacing: 5) {
            if let isOn = info.isOn {
                Circle()
                    .fill(isOn ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
            }
            Text(
                [stateText, chipsetText]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
            )
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .lineLimit(1)
        }
    }

    private var details: some View {
        BluetoothDetails {
            BluetoothDetailRow("bluetooth.spec.state", stateText)
            BluetoothDetailRow("bluetooth.spec.chipset", chipsetText)
            BluetoothDetailRow("bluetooth.spec.firmware", info.firmware)
            BluetoothDetailRow("bluetooth.spec.manufacturer", info.vendor)
            BluetoothDetailRow("bluetooth.spec.ids", info.idString)
            BluetoothDetailRow("bluetooth.spec.transport", transportText)
            BluetoothDetailRow("bluetooth.spec.driver", info.driver)
            BluetoothServicesRow(services: info.services)
            BluetoothMACRow(value: info.macAddress)
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button(action: onRestart) {
                HStack(spacing: 5) {
                    if isRestartingDaemon {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(NSLocalizedString("bluetooth.restart_service", comment: "Restart button"))
                }
            }
            .disabled(isRestartingDaemon || isChangingPower)
            .help(NSLocalizedString("bluetooth.restart_service_help", comment: "Restart button tooltip"))

            Button {
                BluetoothControls.openSettings()
            } label: {
                Label(
                    NSLocalizedString("bluetooth.open_settings", comment: "Settings button"),
                    systemImage: "gear"
                )
            }
        }
        .controlSize(.small)
        .padding(.leading, 48)  // aligned with the title
        .padding(.trailing, 12)
        .padding(.vertical, 9)
    }

    private var stateText: String {
        switch info.isOn {
        case true?: NSLocalizedString("bluetooth.state.on", comment: "On")
        case false?: NSLocalizedString("bluetooth.state.off", comment: "Off")
        case nil: ""
        }
    }

    /// "USB (HS07 port)" on Hackintoshes, where knowing the motherboard port the
    /// Bluetooth device uses helps with USB port mapping; the plain transport elsewhere.
    private var transportText: String {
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
    private var chipsetText: String {
        info.chipset.caseInsensitiveCompare("THIRD_PARTY_DONGLE") == .orderedSame
            ? NSLocalizedString(
                "bluetooth.chipset.thirdParty",
                comment: "Chipset of a non-native controller"
            )
            : info.chipset
    }
}

// MARK: - Device Row

private struct BluetoothDeviceRow: View {
    let device: BluetoothDevice
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) { header }
                .buttonStyle(.plain)
            if isExpanded {
                Divider()
                    .opacity(0.5)
                    .padding(.horizontal, 12)
                details
                    .padding(.vertical, 10)
                    .transition(.opacity)
            }
        }
        .clipped()
        .networkCardBackground(isHovered: isHovered)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol = device.kind.systemImage {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 24, height: 24, alignment: .center)
            } else {
                BluetoothCardIcon(color: .accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                // "Headphones · Apple"
                Text(
                    [device.kind.localizedName, device.vendor]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                )
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let level = device.batteryLevel {
                HStack(spacing: 4) {
                    Text(Self.percent(level))
                        .font(.system(size: 11))
                        .monospacedDigit()
                    Image(systemName: Self.batterySymbol(level))
                        .font(.system(size: 13))
                }
                .foregroundColor(level <= 20 ? .red : .secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    NSLocalizedString("bluetooth.spec.battery", comment: "Battery level")
                )
                .accessibilityValue(Self.percent(level))
            }

            CardChevron(isExpanded: isExpanded)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var details: some View {
        BluetoothDetails {
            BluetoothDetailRow("bluetooth.spec.kind", device.kind.localizedName)
            BluetoothDetailRow("bluetooth.spec.manufacturer", device.vendor)
            BluetoothDetailRow("bluetooth.spec.battery", batteryText)
            BluetoothDetailRow("bluetooth.spec.firmware", device.firmware)
            BluetoothServicesRow(services: device.services)
            BluetoothDetailRow("bluetooth.spec.ids", device.idString)
            BluetoothMACRow(value: device.macAddress)
        }
    }

    /// "45%", or "Left 85%, right 80%, case 60%" for earphones.
    private var batteryText: String {
        var parts = device.batteryMain.map { [Self.percent($0)] } ?? []
        for (key, level) in [
            ("bluetooth.battery.left", device.batteryLeft),
            ("bluetooth.battery.right", device.batteryRight),
            ("bluetooth.battery.case", device.batteryCase),
        ] {
            guard let level else { continue }
            parts.append(
                String(
                    format: NSLocalizedString(key, comment: "Battery of one part"),
                    Self.percent(level)
                )
            )
        }
        return parts.joined(separator: " · ")
    }

    private static func percent(_ level: Int) -> String {
        (Double(level) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private static func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<13: "battery.0"
        case ..<38: "battery.25"
        case ..<63: "battery.50"
        case ..<88: "battery.75"
        default: "battery.100"
        }
    }
}

// MARK: - Card Pieces

private struct CardChevron: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
    }
}

/// Details of a card, aligned with its title.
private struct BluetoothDetails<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .font(.system(size: 12))
            .padding(.leading, 48)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private let detailLabelWidth: CGFloat = 150

/// Left out when the value is empty.
private struct BluetoothDetailRow: View {
    let key: String
    let value: String

    init(_ key: String, _ value: String) {
        self.key = key
        self.value = value
    }

    var body: some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(NSLocalizedString(key, comment: "Bluetooth detail"))
                    .foregroundColor(.secondary)
                    .frame(width: detailLabelWidth, alignment: .leading)
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Each service in its own rounded box, as inline code in Markdown.
private struct BluetoothServicesRow: View {
    let services: [String]

    var body: some View {
        if !services.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(NSLocalizedString("bluetooth.spec.services", comment: "Bluetooth detail"))
                    .foregroundColor(.secondary)
                    .frame(width: detailLabelWidth, alignment: .leading)
                WrappingLayout(spacing: 4) {
                    ForEach(services, id: \.self) { service in
                        Text(service)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Color.primary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                            .help(BluetoothServices.explanation(of: service))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Places its views one after another, on as many lines as needed.
private struct WrappingLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout ()
    ) {
        let origins = arrange(subviews, width: bounds.width).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: .unspecified
            )
        }
    }

    /// Aligns the first line with the label of the row.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect,
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard guide == .firstTextBaseline, let first = subviews.first else { return nil }
        return bounds.minY + first.dimensions(in: .unspecified)[.firstTextBaseline]
    }

    private func arrange(_ subviews: Subviews, width: CGFloat)
        -> (origins: [CGPoint], size: CGSize)
    {
        var origins: [CGPoint] = []
        var size = CGSize.zero
        var x: CGFloat = 0
        var y: CGFloat = 0
        for item in subviews.map({ $0.sizeThatFits(.unspecified) }) {
            if x > 0, x + item.width > width {
                x = 0
                y = size.height + spacing
            }
            origins.append(CGPoint(x: x, y: y))
            size.width = max(size.width, x + item.width)
            size.height = max(size.height, y + item.height)
            x += item.width + spacing
        }
        return (origins, size)
    }
}

private struct BluetoothMACRow: View {
    let value: String

    var body: some View {
        if !value.isEmpty {
            MACAddressRow(
                labelKey: "bluetooth.spec.mac",
                value: value,
                labelWidth: detailLabelWidth
            )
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

/// The rune as the icon of a card, at the size of the SF Symbols of the others.
private struct BluetoothCardIcon: View {
    let color: Color

    var body: some View {
        BluetoothRune()
            .stroke(
                color,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
            .frame(width: 9.5, height: 17)
            .frame(width: 24, height: 24)
    }
}
