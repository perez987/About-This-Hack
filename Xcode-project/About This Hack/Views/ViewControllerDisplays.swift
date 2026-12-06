//
//  ViewControllerDisplays.swift
//  About This Hack
//
//  SwiftUI Displays tab: shows connected displays with icons, names and resolutions
//

import AppKit
import SwiftUI

// MARK: - Displays View

struct DisplaysView: View {
    @State private var displays: [DisplayInfo] =
        DisplaysViewModel.buildDisplayList()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            displayRow
                .padding(.bottom, 12)
            // Divider()
            HStack {
                Spacer()
                Button(
                    NSLocalizedString(
                        "displays.preferences",
                        comment: "Display Preferences button"
                    )
                ) {
                    openDisplayPreferences()
                }
                Spacer()
            }
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            displays = await DisplaysViewModel.refreshDisplayList()
            // Test 2 displays while having only one physical screen, comment out the block after the test.
//            displays += displays.map {
//                DisplayInfo(
//                    name: $0.name + " HG",
//                    resolution: $0.resolution,
//                    refreshRate: $0.refreshRate,
//                    connection: $0.connection,
//                    image: $0.image
//                )
//            }
        }
        // Re-fetch display list whenever the screen configuration changes (e.g.
        // AirPlay or Sidecar connects / disconnects while the tab is already open).
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didChangeScreenParametersNotification
            )
        ) { _ in
            Task {
                displays = await DisplaysViewModel.refreshDisplayList()
            }
        }
    }

    // MARK: - Displays Row

    // No ScrollView here: a horizontal scroll view whose content width follows
    // the detail panel width made its scroller flash while the sidebar
    // animated. The displays are shown one at a time in a carousel with
    // chevrons, page dots and a swipe gesture (hidden for a single display).
    @ViewBuilder
    private var displayRow: some View {
        if displays.isEmpty {
            Text(
                NSLocalizedString("displays.none", comment: "No displays found")
            )
            .foregroundColor(.secondary)
        } else {
            PagedCarousel(items: displays, pageWidth: 280) { info in
                DisplayCard(info: info)
            }
        }
    }

    private func openDisplayPreferences() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.displays"
        ) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Paged Carousel (shared by the Displays and Storage tabs)

/// Shows one card at a time with chevrons, page dots and a swipe gesture.
/// The cards sit side by side in a clipped strip that slides to the selected
/// one, so the slide direction always matches the chevron pressed and nothing
/// depends on the panel width (no scroll view whose scroller could flash
/// while the sidebar animates).
///
/// With a single item the chevrons and dots are hidden but keep their space,
/// so the card does not move or resize when a second item arrives later
/// (the list is refreshed asynchronously after the tab appears).
struct PagedCarousel<Item: Identifiable, Card: View>: View {
    let items: [Item]
    /// Width of one page: wide enough for a card plus its shadow.
    let pageWidth: CGFloat
    @ViewBuilder let card: (Item) -> Card

    @State private var currentIndex = 0

    private let animation = Animation.easeInOut(duration: 0.25)

    private var lastIndex: Int { max(0, items.count - 1) }
    private var isPaged: Bool { items.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                chevron("chevron.left", disabled: currentIndex == 0) {
                    select(currentIndex - 1)
                }

                HStack(alignment: .top, spacing: 0) {
                    ForEach(items) { item in
                        card(item)
                            .frame(width: pageWidth)
                    }
                }
                .offset(x: -CGFloat(currentIndex) * pageWidth)
                .frame(width: pageWidth, alignment: .leading)
                // Room for the card shadow before clipping the other pages.
                .padding(.top, 6)
                .padding(.bottom, 10)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 10)
                        .onEnded { value in
                            if value.translation.width < 0 {
                                select(currentIndex + 1)
                            } else if value.translation.width > 0 {
                                select(currentIndex - 1)
                            }
                        }
                )

                chevron("chevron.right", disabled: currentIndex == lastIndex) {
                    select(currentIndex + 1)
                }
            }

            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { index in
                    Circle()
                        .fill(
                            Color.primary.opacity(
                                index == currentIndex ? 0.7 : 0.2
                            )
                        )
                        .frame(width: 6, height: 6)
                        .contentShape(Rectangle().inset(by: -4))
                        .onTapGesture { select(index) }
                }
            }
            .frame(height: 6)
            .padding(.top, 2)
            .padding(.bottom, 4)
            .opacity(isPaged ? 1 : 0)
            .accessibilityHidden(!isPaged)
        }
        // An item may disappear (display disconnected, volume ejected)
        // while the last card is shown.
        .onChange(of: items.count) { count in
            if currentIndex > count - 1 {
                currentIndex = max(0, count - 1)
            }
        }
    }

    private func select(_ index: Int) {
        let clamped = min(max(index, 0), lastIndex)
        guard clamped != currentIndex else { return }
        withAnimation(animation) {
            currentIndex = clamped
        }
    }

    private func chevron(
        _ systemName: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(
                    disabled ? Color.secondary.opacity(0.2) : Color.primary
                )
                .frame(width: 24, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || !isPaged)
        .opacity(isPaged ? 1 : 0)
        .accessibilityHidden(!isPaged)
    }
}

// MARK: - Display Card

private struct DisplayCard: View {
    let info: DisplayInfo

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: info.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 200)

            Text(info.name)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: 120)
            Text(info.resolution)
                .font(.system(size: 11))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: 120)

            if !info.refreshRate.isEmpty {
                Text(info.refreshRate)
                    .font(.system(size: 11))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(maxWidth: 120)
            }

            if !info.connection.isEmpty {
                Text(info.connection)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(maxWidth: 140)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.1), radius: 6, x: 0, y: 3)
    }
}

// MARK: - Display Info Model

struct DisplayInfo: Identifiable {
    let id: UUID
    let name: String
    let resolution: String
    let refreshRate: String
    /// Localized connection type ("HDMI", "Built-in Display"…), empty when unknown.
    let connection: String
    let image: NSImage

    init(
        id: UUID = UUID(),
        name: String,
        resolution: String,
        refreshRate: String,
        connection: String = "",
        image: NSImage
    ) {
        self.id = id
        self.name = name
        self.resolution = resolution
        self.refreshRate = refreshRate
        self.connection = connection
        self.image = image
    }
}

// MARK: - View Model

enum DisplaysViewModel {
    static func buildDisplayList() -> [DisplayInfo] {
        let collector = HardwareCollector.shared
        let screens = NSScreen.screens
        // Recompute the count at call-time rather than relying on the stored
        // numberOfDisplays (which is fixed at startup).  This ensures that an
        // AirPlay or Sidecar display that was connected AFTER app launch but
        // BEFORE the async refresh completes is still reflected in the initial
        // synchronous render, because NSScreen.screens already includes it.
        let count = max(
            collector.displayNames.isEmpty ? 0 : collector.displayNames.count,
            screens.count
        )
        guard count > 0 else { return [] }
        var result: [DisplayInfo] = []

        for i in 0..<count {
            // Prefer system_profiler data; fall back to NSScreen for displays that
            // appear in NSScreen but were not reported by system_profiler (e.g., when
            // the AirPlay/Sidecar section uses shallower indentation than expected and
            // the parser couldn't pick it up, or on future macOS versions that change
            // the output format).
            let rawName: String =
                if collector.displayNames.indices.contains(i) {
                    collector.displayNames[i]
                } else if screens.indices.contains(i) {
                    screens[i].localizedName
                } else {
                    "Display \(i + 1)"
                }

            let rawRes: String
            if collector.displayRes.indices.contains(i) {
                rawRes = collector.displayRes[i]
            } else if screens.indices.contains(i) {
                let f = screens[i].frame
                rawRes = "\(Int(f.width)) x \(Int(f.height))"
            } else {
                rawRes = ""
            }

            let rawRefreshRate: String
            if collector.displayRefreshRates.indices.contains(i) {
                rawRefreshRate = collector.displayRefreshRates[i]
            } else if screens.indices.contains(i) {
                let hz = Int(screens[i].maximumFramesPerSecond)
                rawRefreshRate = hz > 0 ? "\(hz) Hz" : ""
            } else {
                rawRefreshRate = ""
            }

            let connectionToken =
                collector.displayConnections.indices.contains(i)
                ? collector.displayConnections[i]
                : ""

            let trimName = trimDisplayName(rawName)
            let trimRes = removeParentheses(rawRes)
            let image = displayImage(
                for: trimName,
                rawName: rawName,
                index: i,
                hasBuiltIn: collector.hasBuiltInDisplay
            )

            let display = DisplayInfo(
                name: trimName,
                resolution: trimRes,
                refreshRate: rawRefreshRate,
                connection: localizedConnection(connectionToken),
                image: image
            )
            result.append(display)
        }
        return result
    }

    static func refreshDisplayList() async -> [DisplayInfo] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                HardwareCollector.shared.refreshDisplayData()
                let displays = buildDisplayList()
                continuation.resume(returning: displays)
            }
        }
    }
}

// MARK: - Helpers

extension DisplaysViewModel {
    private static func trimDisplayName(_ name: String) -> String {
        let cleanName = removeParentheses(name)

        // Removed .anchored to search for a word in any part of the string
        if let range = cleanName.range(
            of: "display",
            options: [.caseInsensitive]
        ) {
            // A substring from the beginning to the end of the word "display" inclusive
            let substring = cleanName[..<range.upperBound]
            return String(substring).trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        }
        return cleanName
    }

    /// Turns a connection token from HardwareCollector into a localized label.
    private static func localizedConnection(_ token: String) -> String {
        switch token {
        case "builtin":
            NSLocalizedString(
                "displays.connection.builtin",
                comment: "Built-in display connection"
            )
        case "hdmi":
            NSLocalizedString(
                "displays.connection.hdmi",
                comment: "HDMI connection"
            )
        case "displayport":
            NSLocalizedString(
                "displays.connection.displayport",
                comment: "DisplayPort connection"
            )
        case "dvi":
            NSLocalizedString(
                "displays.connection.dvi",
                comment: "DVI connection"
            )
        case "vga":
            NSLocalizedString(
                "displays.connection.vga",
                comment: "VGA connection"
            )
        case "svideo":
            NSLocalizedString(
                "displays.connection.svideo",
                comment: "S-Video connection"
            )
        case "thunderbolt":
            NSLocalizedString(
                "displays.connection.thunderbolt",
                comment: "Thunderbolt connection"
            )
        case "airplay":
            NSLocalizedString(
                "displays.connection.airplay",
                comment: "AirPlay connection"
            )
        case "sidecar":
            NSLocalizedString(
                "displays.connection.sidecar",
                comment: "Sidecar connection"
            )
        default:
            ""
        }
    }

    private static func removeParentheses(_ text: String) -> String {
        // Regular expressions in ReplacingOccurrences are recompiled for each call.
        // For a couple of screens this is not critical, but for optimization it is better to clear the spaces at the end.
        text.replacingOccurrences(
            of: "\\([^)]+\\)",
            with: "",
            options: .regularExpression
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func displayImage(
        for name: String,
        rawName: String,
        index: Int,
        hasBuiltIn: Bool
    ) -> NSImage {
        let lowerName = name.lowercased()
        let lowerRawName = rawName.lowercased()

        // System icon in case the asset is not found in the bundle
        let fallbackImage =
            NSImage(systemSymbolName: "display", accessibilityDescription: nil)
            ?? NSImage()

        // The first display is built-in: iMac or MacBook
        if index == 0 && hasBuiltIn {
            let imageName =
                lowerName.contains("imac")
                ? genericImacImageNameForCurrentOS()
                : genericMacBookImageNameForCurrentOS()

            return NSImage(named: imageName) ?? fallbackImage
        }

        // External displays or Sidecar/AirPlay (iPad) — check both trimmed and raw name
        // because "AirPlay" / "Sidecar" may appear only inside parentheses in the raw name
        // and removeParentheses() strips them before displayImage receives the trimmed name.
        if lowerName.contains("sidecar") || lowerRawName.contains("sidecar") {
            return NSImage(named: "iPad") ?? fallbackImage
        }

        if lowerName.contains("airplay") || lowerRawName.contains("airplay") {
            return NSImage(named: "iPad") ?? fallbackImage
        }

        return NSImage(named: genericLCDImageNameForCurrentOS())
            ?? fallbackImage
    }

    // MARK: - OS Version Mapping

    // Commented out since it enlarges the app build too much

    private static func genericImacImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericImacBigSur"
        //        case .monterey:
        //            return "genericImacMonterey"
        //        case .ventura:
        //            return "genericImacVentura"
        //        case .sonoma:
        //            return "genericImacSonoma"
        //        case .sequoia:
        //            return "genericImacSequoia"
        //        case .tahoe:
        //            return "genericImacTahoe"
        //        case .goldengate:
        //            return "genericImacGoldenGate"
        //        case .unknown:
        //            return "genericImac"
        //        }
        "genericImac"
    }

    private static func genericLCDImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericLCDBigSur"
        //        case .monterey:
        //            return "genericLCDMonterey"
        //        case .ventura:
        //            return "genericLCDVentura"
        //        case .sonoma:
        //            return "genericLCDSonoma"
        //        case .sequoia:
        //            return "genericLCDSequoia"
        //        case .tahoe:
        //            return "genericLCDTahoe"
        //        case .goldengate:
        //            return "genericLCDGoldenGate"
        //        case .unknown:
        //            return "genericLCD"
        //        }
        "genericLCD"
    }

    private static func genericMacBookImageNameForCurrentOS() -> String {
        //        switch HCVersion.shared.osVersion {
        //        case .bigSur:
        //            return "genericMacBookBigSur"
        //        case .monterey:
        //            return "genericMacBookMonterey"
        //        case .ventura:
        //            return "genericMacBookVentura"
        //        case .sonoma:
        //            return "genericMacBookSonoma"
        //        case .sequoia:
        //            return "genericMacBookSequoia"
        //        case .tahoe:
        //            return "genericMacBookTahoe"
        //        case .goldengate:
        //            return "genericMacBookGoldenGate"
        //        case .unknown:
        //            return "genericMacBook"
        //        }
        "genericMacBook"
    }
}
