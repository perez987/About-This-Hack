//
//  PagedCarousel.swift
//  About This Hack
//
//  Carousel shared by the Displays, Storage and Thunderbolt tabs, with wrap-around paging
//  (based on HardwareCarouselView from iTGower/AboutThisMac, commit b6b6ae8).
//

import SwiftUI

/// Shows one card at a time with chevrons, page dots and a swipe gesture.
/// The cards sit side by side in a clipped strip that slides to the selected
/// one, so the slide direction always matches the chevron pressed and nothing
/// depends on the panel width (no scroll view whose scroller could flash
/// while the sidebar animates).
///
/// Paging wraps around: going past the last card shows the first one, and
/// vice versa. For that the strip has a copy of the last card before the
/// first one and a copy of the first card after the last one: wrapping slides
/// a single page onto the copy, then the strip jumps, without animation, to
/// the real card, which looks the same. Sliding straight to the other end
/// would sweep past every card.
///
/// With a single item the chevrons and dots are hidden but keep their space,
/// so the card does not move or resize when a second item arrives later
/// (the list is refreshed asynchronously after the tab appears).
struct PagedCarousel<Item: Identifiable, Card: View>: View {
    let items: [Item]
    /// Width of one page: wide enough for a card plus its shadow.
    let pageWidth: CGFloat
    /// Going past the last item shows the first one, and vice versa.
    var wrapAround: Bool = true
    @ViewBuilder let card: (Item) -> Card

    @State private var currentIndex = 0
    /// Identity of the card shown, to keep it selected when the list changes.
    @State private var selectedID: Item.ID?
    /// Strip position of the copy being shown while a wrap-around slides;
    /// nil the rest of the time.
    @State private var wrapPosition: Int?

    private static var duration: Double { 0.25 }
    private let animation = Animation.easeInOut(duration: duration)

    private var lastIndex: Int { max(0, items.count - 1) }
    private var isPaged: Bool { items.count > 1 }
    private var hasCopies: Bool { wrapAround && isPaged }
    private var canGoBack: Bool { wrapAround || currentIndex > 0 }
    private var canGoForward: Bool { wrapAround || currentIndex < lastIndex }

    /// A page of the strip: a real card, or a copy at one of its ends.
    private enum Page: Hashable {
        case leadingCopy(Item.ID)
        case card(Item.ID)
        case trailingCopy(Item.ID)

        var isCopy: Bool {
            if case .card = self { return false }
            return true
        }
    }

    private struct StripEntry: Identifiable {
        let id: Page
        let item: Item
    }

    /// The strip: [last copy] + items + [first copy] when wrapping.
    private var strip: [StripEntry] {
        let cards = items.map { StripEntry(id: .card($0.id), item: $0) }
        guard hasCopies, let first = items.first, let last = items.last else {
            return cards
        }
        return [StripEntry(id: .leadingCopy(last.id), item: last)] + cards
            + [StripEntry(id: .trailingCopy(first.id), item: first)]
    }

    /// Strip position shown: the copy during a wrap, else the current card.
    private var stripPosition: Int {
        wrapPosition ?? currentIndex + (hasCopies ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                chevron("chevron.left", disabled: !canGoBack) {
                    previous()
                }

                HStack(alignment: .top, spacing: 0) {
                    ForEach(strip) { entry in
                        card(entry.item)
                            .frame(width: pageWidth)
                            .allowsHitTesting(!entry.id.isCopy)
                            .accessibilityHidden(entry.id.isCopy)
                    }
                }
                .offset(x: -CGFloat(stripPosition) * pageWidth)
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
                                next()
                            } else if value.translation.width > 0 {
                                previous()
                            }
                        }
                )

                chevron("chevron.right", disabled: !canGoForward) {
                    next()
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
        .onAppear {
            selectedID = items.indices.contains(currentIndex)
                ? items[currentIndex].id : nil
        }
        // Keep the same card when the list changes (a volume mounts, a
        // display is connected...); if it is gone (display disconnected,
        // volume ejected), stay within bounds.
        .onChange(of: items.map(\.id)) { ids in
            var index = currentIndex
            if let selectedID, let kept = ids.firstIndex(of: selectedID) {
                index = kept
            } else if index > ids.count - 1 {
                index = max(0, ids.count - 1)
            }
            // Not animated: the card shown stays where it is
            withoutAnimation {
                wrapPosition = nil
                currentIndex = index
            }
            selectedID = ids.indices.contains(index) ? ids[index] : nil
        }
    }

    // MARK: - Navigation

    private func previous() {
        guard isPaged, wrapPosition == nil else { return }
        if currentIndex > 0 {
            select(currentIndex - 1)
        } else if wrapAround {
            wrap(toIndex: lastIndex, viaPosition: 0)
        }
    }

    private func next() {
        guard isPaged, wrapPosition == nil else { return }
        if currentIndex < lastIndex {
            select(currentIndex + 1)
        } else if wrapAround {
            wrap(toIndex: 0, viaPosition: items.count + 1)
        }
    }

    private func select(_ index: Int) {
        guard wrapPosition == nil else { return }
        let clamped = min(max(index, 0), lastIndex)
        guard clamped != currentIndex else { return }
        withAnimation(animation) {
            currentIndex = clamped
        }
        selectedID = items[clamped].id
    }

    /// Slides one page onto the copy at `position`, then shows the real card
    /// at `index` in its place without animation. Paging is ignored while it
    /// slides.
    private func wrap(toIndex index: Int, viaPosition position: Int) {
        withAnimation(animation) {
            wrapPosition = position
            currentIndex = index  // Updates the page dots along with the slide
        }
        selectedID = items[index].id
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration + 0.05) {
            withoutAnimation { wrapPosition = nil }
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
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
