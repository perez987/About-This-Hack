//
//  ViewControllerAudio.swift
//  About This Hack
//
//  SwiftUI Audio tab of Hackintoshes: first the card of the audio system (driver,
//  codec, layout ID...), retrieved from the IORegistry, then the default sound
//  output and input, with the cards of real Macs (ViewControllerMacAudio.swift).
//

import SwiftUI

// MARK: - Audio View

struct AudioView: View {
    var body: some View {
        AudioDevicesView(showsOnlyDefault: true) {
            AudioSystemCard()
                .padding(.bottom, 8)
        }
    }
}

// MARK: - Audio System Card

/// What gives sound to the Hackintosh, as the controller card of the Bluetooth
/// tab: starts expanded, and collapses with its chevron.
private struct AudioSystemCard: View {
    private let viewModel = AudioViewModel()

    @State private var isExpanded = true
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)
            if isExpanded {
                Divider()
                    .opacity(0.5)
                    .padding(.horizontal, 12)
                details
                    .font(.system(size: 12))
                    .padding(.leading, 48)  // aligned with the title
                    .padding(.trailing, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(NSLocalizedString("audio.system", comment: "Title of the audio system card"))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                // "AppleALC · Realtek ALC1220"
                let summary = [viewModel.driver, viewModel.codecName]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var details: some View {
        if viewModel.hasData {
            specsSection
        } else {
            Text(NSLocalizedString("audio.none", comment: "No audio codec info"))
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Specs Section

    private var specsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.driver.isEmpty {
                AudioSpecRow(
                    label: isExternalDevice
                        ? NSLocalizedString(
                            "audio.spec.transport",
                            comment: "Transport label"
                        )
                        : NSLocalizedString(
                            "audio.spec.driver",
                            comment: "Driver label"
                        ),
                    value: viewModel.driver
                )
            }
            if viewModel.driver == "IOAudioHDA" {
                // Credit to the developer of IOAudioHDA (chris1111).
                AudioSpecRow(
                    label: NSLocalizedString(
                        "audio.spec.developer",
                        comment: "Developer label (IOAudioHDA only)"
                    ),
                    value: "chris1111"
                )
            }
            if !viewModel.codecName.isEmpty {
                AudioSpecRow(
                    label: isExternalDevice
                        ? NSLocalizedString(
                            "audio.spec.product",
                            comment: "Product label"
                        )
                        : NSLocalizedString(
                            "audio.spec.codec",
                            comment: "Codec label"
                        ),
                    value: viewModel.codecName,
                    tooltip: viewModel.codecTooltip
                )
            }
            if !viewModel.vendorName.isEmpty {
                AudioSpecRow(
                    label: isDisplayAudio
                        ? NSLocalizedString(
                            "audio.spec.graphics_card",
                            comment: "Graphics card label"
                        )
                        : NSLocalizedString(
                            "audio.spec.vendor",
                            comment: "Vendor label"
                        ),
                    value: viewModel.vendorName,
                    tooltip: viewModel.vendorTooltip
                )
            }
            if !viewModel.deviceName.isEmpty {
                AudioSpecRow(
                    label: viewModel.driver == "eqMac"
                        ? NSLocalizedString(
                            "audio.spec.product",
                            comment: "Product label"
                        )
                        : NSLocalizedString(
                            "audio.spec.device_id",
                            comment: "Device ID label"
                        ),
                    value: viewModel.deviceName,
                    tooltip: viewModel.deviceTooltip
                )
            }
            if !viewModel.layoutId.isEmpty {
                AudioSpecRow(
                    label: NSLocalizedString(
                        "audio.spec.layout_id",
                        comment: "Layout ID label"
                    ),
                    value: viewModel.layoutId
                )
            }
        }
    }

    /// USB, HDMI and DisplayPort outputs: the driver row names the transport
    /// and the codec row the product.
    private var isExternalDevice: Bool {
        ["USB", "HDMI", "DisplayPort"].contains(viewModel.driver)
    }

    /// HDMI and DisplayPort audio: the vendor row names the graphics card.
    private var isDisplayAudio: Bool {
        ["HDMI", "DisplayPort"].contains(viewModel.driver)
    }
}

// MARK: - Audio Spec Row

private struct AudioSpecRow: View {
    let label: String
    let value: String
    var tooltip: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundColor(.secondary)
                .frame(width: 150, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .help(tooltip)
        }
    }
}

// MARK: - View Model

struct AudioViewModel {
    let codecName: String
    let vendorName: String
    let deviceName: String
    let layoutId: String
    let driver: String
    let hasData: Bool
    let codecTooltip: String
    let vendorTooltip: String
    let deviceTooltip: String

    init() {
        let info = HCAudio.shared.getAudioInfo()
        codecName = info.codecName
        vendorName = info.vendorName
        deviceName = info.deviceName
        layoutId = info.layoutId
        driver = info.driver
        hasData =
            !info.vendorName.isEmpty || !info.codecName.isEmpty
            || !info.layoutId.isEmpty || !info.deviceName.isEmpty
        codecTooltip = info.codecHex
        vendorTooltip = info.vendorHex
        deviceTooltip = info.deviceHex
    }
}
