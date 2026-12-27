//
//  ViewControllerMacAudio.swift
//  About This Hack
//
//  SwiftUI Audio tab of real Macs, in the style of the Bluetooth and USB tabs:
//  one small card per sound output and input device, with its volume and mute
//  controls, below a large symbol. Cards expand with their chevron. Follows the changes made elsewhere
//  (volume keys, System Settings, devices plugged in) while the tab is shown.
//  The content comes from the Audio tab of AboutThisMac. Hackintoshes show the
//  default output and input below their audio codec, in AudioView
//  (ViewControllerAudio.swift).
//

import SwiftUI

// MARK: - Mac Audio View

struct MacAudioView: View {
    var body: some View {
        AudioDevicesView { AudioTabIcon() }
    }
}

/// The symbol of the tab in large, above the devices: real Macs have no audio
/// system card, and often just one output and one input.
private struct AudioTabIcon: View {
    var body: some View {
        Image(systemName: "waveform.circle.fill")
            .font(.system(size: 72))
            .symbolRenderingMode(.hierarchical)
            .foregroundColor(.accentColor)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .accessibilityHidden(true)
    }
}

// MARK: - Devices View

/// Output and input devices, below an optional header.
struct AudioDevicesView<Header: View>: View {
    /// Only the output and the input macOS uses now, without the other devices.
    var showsOnlyDefault = false
    @ViewBuilder let header: Header

    @State private var devices: [AudioDevice]? = HCAudioDevices.shared.cachedDevices()
    @State private var expandedID: String?

    var body: some View {
        Group {
            if let devices {
                content(devices)
            } else {
                LoadingView()
            }
        }
        .task {
            // Observed from before the first reading, so no change is missed.
            let changes = AudioChanges.stream()
            await reload()
            for await _ in changes {
                // Dragging a slider signals many changes in a row.
                try? await Task.sleep(nanoseconds: 50_000_000)
                await reload()
            }
        }
    }

    private func reload() async {
        let fresh = await Task.detached(priority: .userInitiated) {
            HCAudioDevices.shared.refresh()
        }.value
        guard !Task.isCancelled, fresh != devices else { return }
        if let devices, devices.map(\.id) != fresh.map(\.id) {
            withAnimation(.easeInOut(duration: 0.25)) { self.devices = fresh }
        } else {
            devices = fresh
        }
    }

    private func content(_ allDevices: [AudioDevice]) -> some View {
        let devices = showsOnlyDefault ? allDevices.filter(\.isDefault) : allDevices
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    header
                    section(
                        "audio.output",
                        noneKey: "audio.output.none",
                        devices: devices.filter { !$0.isInput },
                        proxy: proxy
                    )
                    section(
                        "audio.input",
                        noneKey: "audio.input.none",
                        devices: devices.filter(\.isInput),
                        proxy: proxy
                    )
                    .padding(.top, 8)
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            // With scroll bars always visible, the cards would get narrower each
            // time a card expands.
            .scrollIndicators(.never)
            // Keeps the content from scrolling under the title bar, which is
            // transparent in glass windows.
            .padding(.top, 1)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func section(
        _ titleKey: String, noneKey: String, devices: [AudioDevice],
        proxy: ScrollViewProxy
    ) -> some View {
        VStack(spacing: 10) {
            Text(NSLocalizedString(titleKey, comment: "Header of the output or input devices"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)

            if devices.isEmpty {
                Text(NSLocalizedString(noneKey, comment: "No output or input device"))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            }
            ForEach(devices) { device in
                AudioDeviceCard(
                    device: device,
                    showsDefaultBadge: devices.count > 1,
                    isExpanded: expandedID == device.id,
                    onToggle: { toggle(device.id, proxy: proxy) }
                )
                .id(device.id)
                .transition(.opacity)
            }
        }
    }

    /// One card expanded at a time, scrolled into view when it does not fit.
    private func toggle(_ id: String, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedID = expandedID == id ? nil : id
        }
        guard expandedID == id else { return }
        Task {
            // Once the card has its final height.
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(id)
            }
        }
    }
}

// MARK: - Device Card

private struct AudioDeviceCard: View {
    let device: AudioDevice
    let showsDefaultBadge: Bool
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) { header }
                .buttonStyle(.plain)
            if isExpanded {
                divider
                details
                    .padding(.vertical, 10)
                    .transition(.opacity)
            }
            divider
            AudioVolumeControls(device: device)
                .padding(.leading, 48)  // aligned with the name
                .padding(.trailing, 12)
                .padding(.vertical, 9)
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

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: device.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                // "Built-in · Apple Inc."
                Text(
                    [device.transport.localizedName, device.manufacturer]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                )
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if showsDefaultBadge && device.isDefault {
                Text(NSLocalizedString("audio.default", comment: "Badge of the device in use"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("audio.spec.transport", device.transport.localizedName)
            row("audio.spec.product", device.name)
            row("audio.spec.vendor", device.manufacturer)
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
                Text(NSLocalizedString(key, comment: "Audio device detail"))
                    .foregroundColor(.secondary)
                    .frame(width: 150, alignment: .leading)
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Volume Controls

/// Mute button, volume slider and percentage.
private struct AudioVolumeControls: View {
    let device: AudioDevice

    /// Follows the pointer while the slider is dragged, the device otherwise.
    @State private var volume: Double
    @State private var isDragging = false

    init(device: AudioDevice) {
        self.device = device
        _volume = State(initialValue: Double(device.volume ?? 0))
    }

    private var isMuted: Bool { device.isMuted == true }

    var body: some View {
        HStack(spacing: 10) {
            if device.isMuted != nil {
                Button {
                    AudioControls.setMuted(!isMuted, of: device)
                } label: {
                    Image(systemName: symbol)
                        .foregroundColor(isMuted ? .red : .primary)
                        .frame(width: 18, height: 14)
                }
                .help(muteTitle)
                .accessibilityLabel(muteTitle)
            }

            if device.volume != nil {
                Slider(
                    value: Binding(
                        get: { volume },
                        set: {
                            volume = $0
                            AudioControls.setVolume(Float($0), of: device)
                        }
                    ),
                    in: 0...1
                ) {
                    Text(volumeTitle)
                } onEditingChanged: {
                    isDragging = $0
                }
                .labelsHidden()
                .opacity(isMuted ? 0.5 : 1)
                .help(volumeTitle)

                Text(volume.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                    .frame(width: 40, alignment: .trailing)
            } else {
                Text(NSLocalizedString("audio.volume.none", comment: "Device without volume control"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer(minLength: 0)
            }
        }
        .controlSize(.small)
        .onChange(of: device.volume) { newValue in
            if !isDragging { volume = Double(newValue ?? 0) }
        }
    }

    private var symbol: String {
        device.isInput
            ? (isMuted ? "mic.slash.fill" : "mic.fill")
            : (isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    private var muteTitle: String {
        isMuted
            ? NSLocalizedString("audio.unmute", comment: "Mute button when muted")
            : NSLocalizedString("audio.mute", comment: "Mute button")
    }

    private var volumeTitle: String {
        device.isInput
            ? NSLocalizedString("audio.volume.input", comment: "Input volume slider")
            : NSLocalizedString("audio.volume.output", comment: "Output volume slider")
    }
}
