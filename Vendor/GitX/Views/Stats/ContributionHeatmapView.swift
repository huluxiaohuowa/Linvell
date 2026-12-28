import AppKit
import SwiftUI

struct ContributionHeatmapView: View {
    let weeks: [HeatmapWeek]
    var compact: Bool = false
    let scrollTracker: ScrollActivityTracker
    var onSelectDay: ((DailyContribution) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var pointer = HeatmapPointer()
    @State private var hoveredCell: HeatmapCell?
    @State private var selectedDayId: String?

    private var cellSize: CGFloat { compact ? 11 : 13.5 }
    private var spacing: CGFloat { compact ? 3 : 3.5 }
    private var step: CGFloat { cellSize + spacing }
    private var cornerRadius: CGFloat { compact ? 2.5 : 3.2 }
    private var weekdayLabels: [String] {
        lang.isEnglish ? ["Sun", "", "Tue", "", "Thu", "", "Sat"] : ["日", "", "二", "", "四", "", "六"]
    }

    private var gridWidth: CGFloat {
        max(cellSize, CGFloat(weeks.count) * step - spacing)
    }

    private var gridHeight: CGFloat {
        7 * step - spacing
    }

    var body: some View {
        let hoveredDay = hoveredCell?.day(in: weeks)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    // Month headers
                    HStack(spacing: spacing) {
                        Spacer().frame(width: 20)
                        ForEach(weeks) { week in
                            ZStack(alignment: .leading) {
                                Color.clear.frame(width: cellSize, height: 14)
                                if week.monthLabel != nil {
                                    Text(DateDisplay.monthLabel(from: week.startDate, language: lang))
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                }
                            }
                        }
                    }

                    // Single-Canvas 53x7 grid (1 view + 1 hover tracker instead of 371)
                    HStack(alignment: .top, spacing: spacing) {
                        VStack(spacing: spacing) {
                            ForEach(0..<7, id: \.self) { dayIdx in
                                Text(weekdayLabels[dayIdx])
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 18, height: cellSize, alignment: .trailing)
                            }
                        }
                        .padding(.trailing, 2)

                        Canvas { context, _ in
                            let hoveredId = hoveredDay?.id
                            let selectedId = selectedDayId
                            let size = CGSize(width: cellSize, height: cellSize)
                            let strokeColor = scheme == .dark ? Color.white.opacity(0.75) : Color.black.opacity(0.65)

                            for (weekIdx, week) in weeks.enumerated() {
                                let x = CGFloat(weekIdx) * step
                                for dayIdx in 0..<7 {
                                    guard let day = week.days[safe: dayIdx] ?? nil else { continue }
                                    let y = CGFloat(dayIdx) * step
                                    let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
                                    let path = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
                                    context.fill(path, with: .color(GitXTheme.heatmapColor(level: day.intensityLevel, scheme: scheme)))
                                    if day.id == hoveredId || day.id == selectedId {
                                        context.stroke(path, with: .color(strokeColor), lineWidth: 1.2)
                                    }
                                }
                            }
                        }
                        .frame(width: gridWidth, height: gridHeight)
                        .contentShape(Rectangle())
                        .background(HeatmapPointerReader(pointer: pointer).allowsHitTesting(false))
                        .onContinuousHover { phase in
                            guard !scrollTracker.isScrolling else { return }
                            switch phase {
                            case let .active(location): updateHover(at: location)
                            case .ended: updateHover(at: nil)
                            }
                        }
                        .onChange(of: scrollTracker.isScrolling) { _, scrolling in
                            // A stationary pointer may not get another hover event after momentum ends.
                            updateHover(at: scrolling ? nil : pointer.location)
                        }
                        .onTapGesture(coordinateSpace: .local) { location in
                            if let hit = cell(at: location)?.day(in: weeks) {
                                selectedDayId = hit.id
                                onSelectDay?(hit)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .onScrollPhaseChange { _, phase in
                scrollTracker.setScrolling(phase != .idle, source: .heatmap)
            }
            .onDisappear { scrollTracker.setScrolling(false, source: .heatmap) }

            // Footer: Live hover detail + intensity legend (fixed height prevents card jumping on hover)
            HStack(spacing: 12) {
                Group {
                    if let hoveredDay {
                        HStack(spacing: 6) {
                            Text(DateDisplay.fullDateString(from: hoveredDay.date, language: lang))
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(lang.t("· \(hoveredDay.count) 次提交", "· \(hoveredDay.count) commits"))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(hoveredDay.count > 0 ? Color(hex: 0x1E8E62) : .secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            if !hoveredDay.repoBreakdown.isEmpty {
                                let summary = hoveredDay.repoBreakdown
                                    .sorted { $0.value > $1.value }
                                    .prefix(3)
                                    .map { "\($0.key) \($0.value)" }
                                    .joined(separator: " / ")
                                Text("(\(summary))")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    } else {
                        Text(compact ? lang.t("悬停格子查看当日各仓库提交分布", "Hover cells to inspect repo commit breakdown") : lang.t("悬停查看详情，点击任意日期可查看当日仓库明细", "Hover for details, click any day for repo breakdown"))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Text(lang.t("少", "Less"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    ForEach(0...4, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(GitXTheme.heatmapColor(level: level, scheme: scheme))
                            .frame(width: 10, height: 10)
                    }
                    Text(lang.t("多", "More"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                .fixedSize()
            }
            .frame(height: 18)
        }
    }

    private func cell(at location: CGPoint) -> HeatmapCell? {
        HeatmapCell(at: location, cellSize: cellSize, spacing: spacing, weekCount: weeks.count)
    }

    private func updateHover(at location: CGPoint?) {
        let cell = location.flatMap(cell(at:))
        if hoveredCell != cell { hoveredCell = cell }
    }
}

struct HeatmapCell: Equatable {
    let week: Int
    let weekday: Int

    init?(at point: CGPoint, cellSize: CGFloat, spacing: CGFloat, weekCount: Int) {
        let step = cellSize + spacing
        guard point.x >= 0, point.y >= 0,
              point.x < CGFloat(weekCount) * step, point.y < 7 * step else { return nil }
        week = Int(point.x / step)
        weekday = Int(point.y / step)
        guard point.x - CGFloat(week) * step < cellSize,
              point.y - CGFloat(weekday) * step < cellSize else { return nil }
    }

    func day(in weeks: [HeatmapWeek]) -> DailyContribution? {
        guard let days = weeks[safe: week]?.days else { return nil }
        return days[safe: weekday] ?? nil
    }
}

/// One passive view for the entire grid. Convert once at rest, including any
/// horizontal movement inside the nested scroll view and vertical page offset.
@MainActor
private final class HeatmapPointer {
    weak var view: NSView?

    var location: CGPoint? {
        guard let view, let window = view.window, window.isVisible,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return nil }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.visibleRect.contains(point) ? point : nil
    }
}

private struct HeatmapPointerReader: NSViewRepresentable {
    let pointer: HeatmapPointer

    final class FlippedView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> FlippedView {
        let view = FlippedView()
        pointer.view = view
        return view
    }

    func updateNSView(_ nsView: FlippedView, context: Context) {}
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
