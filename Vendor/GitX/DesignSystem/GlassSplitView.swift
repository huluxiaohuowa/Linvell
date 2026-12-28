import AppKit
import SwiftUI

enum GlassSplitAxis {
    case horizontal
    case vertical
}

enum GlassSplitFocus: String, CaseIterable, Identifiable, Codable, Sendable {
    case firstOnly
    case both
    case secondOnly

    var id: String { rawValue }
}

enum GlassSplitSizing {
    /// Maintains a preferred ratio of usable space when the container resizes.
    case proportional(defaultFraction: CGFloat)
    /// Maintains a preferred point size for the first pane when the container resizes.
    case fixedFirst(defaultSize: CGFloat, maxFirst: CGFloat? = nil)
}

/// Reusable floating pill resize handle used by `GlassSplitView` and the main sidebar divider.
/// Provides native `↔`/`↕` hover & drag cursors, smooth spring pill feedback, and double-click reset.
struct GlassSplitResizeHandle: View {
    let axis: GlassSplitAxis
    let hitThickness: CGFloat
    let crossLength: CGFloat
    var showHairline: Bool = false
    var accentColor: Color = Color(hex: 0x3B82F6)
    let coordinateSpaceName: AnyHashable
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDoubleClick: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovering = false
    @State private var isDragging = false
    @State private var isCursorPushed = false

    private var resizeCursor: NSCursor {
        axis == .horizontal ? .resizeLeftRight : .resizeUpDown
    }

    var body: some View {
        let maxPillLength = max(16, min(56, crossLength - 32))
        let idleLength = min(28, maxPillLength)
        let hoverLength = min(42, maxPillLength)
        let dragLength = min(54, maxPillLength)

        let pillLength: CGFloat = isDragging ? dragLength : (isHovering ? hoverLength : idleLength)
        let pillThickness: CGFloat = isDragging ? 4 : (isHovering ? 3.5 : 3)

        let pillColor: Color = {
            if isDragging {
                return accentColor
            }
            if isHovering {
                return scheme == .dark ? Color.white.opacity(0.42) : Color.black.opacity(0.28)
            }
            return scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.10)
        }()

        let hairlineColor: Color = {
            if isDragging {
                return accentColor.opacity(0.35)
            }
            return GitXTheme.cardBorder(scheme: scheme)
        }()

        ZStack {
            Color.clear

            if showHairline {
                Rectangle()
                    .fill(hairlineColor)
                    .frame(
                        width: axis == .horizontal ? 1 : crossLength,
                        height: axis == .horizontal ? crossLength : 1
                    )
                    .animation(.easeOut(duration: 0.14), value: isDragging)
            }

            Capsule(style: .continuous)
                .fill(pillColor)
                .frame(
                    width: axis == .horizontal ? pillThickness : pillLength,
                    height: axis == .horizontal ? pillLength : pillThickness
                )
                .shadow(
                    color: isDragging ? accentColor.opacity(0.45) : Color.clear,
                    radius: isDragging ? 6 : 0,
                    x: 0,
                    y: 0
                )
                .animation(.spring(response: 0.2, dampingFraction: 0.8), value: isHovering)
                .animation(.spring(response: 0.16, dampingFraction: 0.82), value: isDragging)
        }
        .frame(
            width: axis == .horizontal ? hitThickness : crossLength,
            height: axis == .horizontal ? crossLength : hitThickness
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            syncCursor()
        }
        .onTapGesture(count: 2) {
            onDoubleClick()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        syncCursor()
                    }
                    resizeCursor.set()
                    let delta = axis == .horizontal ? value.translation.width : value.translation.height
                    onDragChanged(delta)
                }
                .onEnded { _ in
                    isDragging = false
                    onDragEnded()
                    syncCursor()
                }
        )
        .onDisappear {
            isHovering = false
            isDragging = false
            syncCursor()
        }
    }

    private func syncCursor() {
        let shouldShow = isHovering || isDragging
        if shouldShow && !isCursorPushed {
            isCursorPushed = true
            resizeCursor.push()
        } else if !shouldShow && isCursorPushed {
            isCursorPushed = false
            NSCursor.pop()
        }
    }
}

/// Custom floating-card split container replacing AppKit's full-bleed hairline `HSplitView`/`VSplitView`.
/// Leaves a clean breathing gap between rounded glass cards with a quiet, tactile pill grabber
/// that expands on hover, glows on drag, and resets on double-click.
struct GlassSplitView<First: View, Second: View>: View {
    let axis: GlassSplitAxis
    let sizing: GlassSplitSizing
    var minFirst: CGFloat = 180
    var minSecond: CGFloat = 180
    var spacing: CGFloat = 12
    var focus: GlassSplitFocus = .both
    /// Fraction for proportional layouts, points for fixed layouts. Persist only when dragging ends.
    var preferredSize: Binding<CGFloat?>? = nil
    var accentColor: Color = Color(hex: 0x3B82F6)
    @ViewBuilder let first: () -> First
    @ViewBuilder let second: () -> Second

    @State private var localSize: CGFloat?
    @State private var dragStartFirstSize: CGFloat?
    @State private var coordinateSpaceId = UUID()

    var body: some View {
        GeometryReader { geo in
            let totalWidth = max(0, geo.size.width)
            let totalHeight = max(0, geo.size.height)
            let totalLength = axis == .horizontal ? totalWidth : totalHeight
            let sizes = resolvedSizes(for: totalLength)

            let horizontal = axis == .horizontal
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let firstLength = focus == .firstOnly ? totalLength : sizes.first
            let secondLength = focus == .secondOnly ? totalLength : sizes.second

            // Keep both subtrees mounted. Replacing a pane on focus changes loses
            // its text editor draft, scroll position and nested split state.
            layout {
                first()
                    .frame(width: horizontal ? firstLength : totalWidth, height: horizontal ? totalHeight : firstLength)
                    .splitPaneHidden(focus == .secondOnly, horizontal: horizontal)

                if focus == .both {
                    GlassSplitResizeHandle(
                        axis: axis,
                        hitThickness: spacing,
                        crossLength: horizontal ? totalHeight : totalWidth,
                        accentColor: accentColor,
                        coordinateSpaceName: coordinateSpaceId,
                        onDragChanged: { delta in
                            let base = dragStartFirstSize ?? sizes.first
                            dragStartFirstSize = base
                            updateSplit(targetFirstSize: base + delta, totalLength: totalLength)
                        },
                        onDragEnded: finishDrag,
                        onDoubleClick: resetSplit
                    )
                    .zIndex(4)
                }

                second()
                    .frame(width: horizontal ? secondLength : totalWidth, height: horizontal ? totalHeight : secondLength)
                    .splitPaneHidden(focus == .firstOnly, horizontal: horizontal)
            }
            .frame(width: totalWidth, height: totalHeight, alignment: .topLeading)
        }
        .coordinateSpace(name: coordinateSpaceId)
    }

    private func finishDrag() {
        dragStartFirstSize = nil
        if let preferredSize, let localSize {
            preferredSize.wrappedValue = localSize
            self.localSize = nil
        }
    }

    private func resetSplit() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            localSize = nil
            preferredSize?.wrappedValue = nil
        }
    }

    private func resolvedSizes(for totalLength: CGFloat) -> (first: CGFloat, second: CGFloat) {
        let usable = max(0, totalLength - spacing)
        guard usable > 0 else { return (0, 0) }

        let preference = localSize ?? preferredSize?.wrappedValue
        let desired: CGFloat
        let upperLimit: CGFloat
        switch sizing {
        case let .proportional(defaultFraction):
            let fraction = preference ?? defaultFraction
            desired = usable * fraction
            upperLimit = usable
        case let .fixedFirst(defaultSize, maxFirst):
            desired = preference ?? defaultSize
            upperLimit = maxFirst ?? usable
        }

        let (effectiveMin, effectiveMax) = clampedBounds(usable: usable, upperLimit: upperLimit)
        let firstSize = min(effectiveMax, max(effectiveMin, desired)).rounded()
        let secondSize = max(0, usable - firstSize)
        return (firstSize, secondSize)
    }

    private func updateSplit(targetFirstSize: CGFloat, totalLength: CGFloat) {
        let usable = max(0, totalLength - spacing)
        guard usable > 0 else { return }

        let upperLimit: CGFloat
        switch sizing {
        case .proportional:
            upperLimit = usable
        case let .fixedFirst(_, maxFirst):
            upperLimit = maxFirst ?? usable
        }

        let (effectiveMin, effectiveMax) = clampedBounds(usable: usable, upperLimit: upperLimit)
        let clamped = min(effectiveMax, max(effectiveMin, targetFirstSize))

        switch sizing {
        case .proportional:
            localSize = clamped / usable
        case .fixedFirst:
            localSize = clamped
        }
    }

    private func clampedBounds(usable: CGFloat, upperLimit: CGFloat) -> (min: CGFloat, max: CGFloat) {
        if usable < minFirst + minSecond {
            let minSum = max(1, minFirst + minSecond)
            let scaledMin = min(usable, usable * (minFirst / minSum))
            let scaledMax = max(scaledMin, min(upperLimit, usable))
            return (scaledMin, scaledMax)
        }
        let low = minFirst
        let high = max(low, min(upperLimit, usable - minSecond))
        return (low, high)
    }
}

private extension View {
    func splitPaneHidden(_ hidden: Bool, horizontal: Bool) -> some View {
        // Collapse only the outer frame, without giving the contents a zero-sized viewport.
        frame(width: hidden && horizontal ? 0 : nil, height: hidden && !horizontal ? 0 : nil)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .disabled(hidden)
    }
}
