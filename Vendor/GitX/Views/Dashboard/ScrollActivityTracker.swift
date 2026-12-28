import Observation

@MainActor
@Observable
final class DashboardCardHover {
    fileprivate(set) var isHovered = false
}

/// Track pointer entry/exit even during momentum scrolling. Only the visible
/// hover state changes at the scroll boundaries, never for every passing row.
@MainActor
@Observable
final class ScrollActivityTracker {
    enum Source { case dashboard, heatmap }

    @ObservationIgnored private var activeSources: Set<Source> = []
    private(set) var isScrolling = false
    @ObservationIgnored private weak var cardUnderPointer: DashboardCardHover?

    func setScrolling(_ active: Bool, source: Source = .dashboard) {
        if active {
            activeSources.insert(source)
        } else {
            activeSources.remove(source)
        }
        let scrolling = !activeSources.isEmpty
        guard isScrolling != scrolling else { return }
        isScrolling = scrolling
        cardUnderPointer?.isHovered = !scrolling
    }

    func setPointer(inside: Bool, card: DashboardCardHover) {
        if inside {
            guard cardUnderPointer !== card else { return }
            if !isScrolling { cardUnderPointer?.isHovered = false }
            cardUnderPointer = card
            if !isScrolling { card.isHovered = true }
        } else if cardUnderPointer === card {
            cardUnderPointer = nil
            if !isScrolling { card.isHovered = false }
        }
    }
}
