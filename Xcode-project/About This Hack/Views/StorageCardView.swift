//
//  StorageCardView.swift
//  About This Hack
//
//  Card shown for each volume in the Storage tab carousel, with its eject button.
//

import AppKit
import SwiftUI

// MARK: - Storage Card

struct StorageCard: View {
    let volume: StorageVolume
    @Binding var cachedDetails: [DetailItem]?
    @State private var showPopover = false
    @State private var isEjecting = false
    @State private var ejectError: String?

    private var tintColor: Color {
        if volume.usedFraction >= 0.9 { return .red }
        if volume.usedFraction >= 0.75 { return .orange }
        return .accentColor
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: volume.image)
                .resizable()
                // Tints only template images: the SF Symbol of a Thunderbolt bus
                .foregroundStyle(Color.accentColor)
                .aspectRatio(contentMode: .fit)
                .frame(width: volume.iconSize, height: volume.iconSize)
                // Same slot for every card, so text and bar stay aligned
                .frame(width: 120, height: 120)
                .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)

            Text(volume.summary)
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if volume.showsUsage {
                usageBar
            }
        }
        .contentShape(Rectangle())
        .linkPointer()
        .onTapGesture { showPopover.toggle() }
        .overlay(alignment: .topTrailing) {
            if volume.isEjectable {
                EjectButton(isEjecting: isEjecting, action: eject)
            }
        }
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            StorageDetailsPopover(
                volume: volume,
                cachedDetails: $cachedDetails
            )
        }
        .alert(
            String(
                format: NSLocalizedString(
                    "storage.eject_error_title",
                    comment: "Eject failed alert title"
                ),
                volume.name
            ),
            isPresented: Binding(
                get: { ejectError != nil },
                set: { if !$0 { ejectError = nil } }
            )
        ) {
            // No actions: SwiftUI adds a localized OK button
        } message: {
            Text(ejectError ?? "")
        }
    }

    private var usageBar: some View {
        VStack(spacing: 4) {
            ProgressView(value: volume.usedFraction, total: 1.0)
                .progressViewStyle(.linear)
                .tint(tintColor)
                .frame(maxWidth: 260)
            HStack {
                Spacer()
                Text(
                    String(
                        format: "%.0f%%",
                        min(volume.usedFraction * 100, 100)
                    )
                )
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(.primary)
            }
            .frame(maxWidth: 260)
        }
    }

    private func eject() {
        guard !isEjecting else { return }
        isEjecting = true
        showPopover = false
        Task {
            do {
                // On success the unmount notification removes this card
                try await StorageViewModel.eject(
                    mountPoint: volume.id,
                    bsdName: volume.ejectBSDName
                )
            } catch {
                ejectError = error.localizedDescription
            }
            isEjecting = false
        }
    }
}

// MARK: - Eject Button

private struct EjectButton: View {
    let isEjecting: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if isEjecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundColor(.primary.opacity(isHovering ? 0.95 : 0.65))
            .frame(width: 26, height: 26)
            .background(
                Circle().fill(Color.primary.opacity(isHovering ? 0.18 : 0.07))
            )
            .overlay(
                Circle().stroke(
                    Color.primary.opacity(isHovering ? 0.3 : 0.12),
                    lineWidth: 1
                )
            )
            .scaleEffect(isHovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isEjecting)
        .help(NSLocalizedString("storage.eject", comment: "Eject button"))
        .onHover { isHovering = $0 }
    }
}
