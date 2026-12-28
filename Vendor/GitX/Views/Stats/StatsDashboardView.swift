import Charts
import SwiftUI

enum StatsDashboardMode {
    case global
    case singleRepo(SavedRepository)
}

struct StatsDashboardView: View {
    let mode: StatsDashboardMode
    let scrollTracker: ScrollActivityTracker
    var externalStats: StatsSnapshot? = nil
    var externalLoading: Bool = false
    var onRefresh: (() async -> Void)? = nil

    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var selectedDay: DailyContribution?
    @State private var isRefreshHovered = false

    private var stats: StatsSnapshot? {
        switch mode {
        case .global: return store.globalStats
        case .singleRepo: return externalStats
        }
    }

    private var isLoading: Bool {
        switch mode {
        case .global: return store.isLoadingGlobalStats
        case .singleRepo: return externalLoading
        }
    }

    private var accentIndex: Int {
        switch mode {
        case .global: return 3
        case let .singleRepo(repo): return repo.accentIndex
        }
    }

    private var titleText: String {
        switch mode {
        case .global: return lang.t("全局提交统计", "Global Commit Statistics")
        case let .singleRepo(repo): return lang.t("\(repo.name) 仓库洞察", "\(repo.name) Insights")
        }
    }

    private var subtitleText: String {
        switch mode {
        case .global: return lang.t("汇总全部本地仓库近一年的提交活动、连续天数与项目投入分布", "Commit activity, streaks, and repository breakdown across the past year")
        case .singleRepo: return lang.t("分析本仓库近一年的提交热力图、周频次趋势、贡献者与热点文件", "Yearly commit heatmap, weekly trend, contributors, and hot files")
        }
    }

    private var isSingleRepo: Bool {
        if case .singleRepo = mode { return true }
        return false
    }

    private var sectionSpacing: CGFloat { isSingleRepo ? 12 : 18 }
    private var horizontalPadding: CGFloat { isSingleRepo ? 16 : 24 }
    private var topPadding: CGFloat { isSingleRepo ? 0 : 18 }
    private var cardCornerRadius: CGFloat { isSingleRepo ? 16 : 20 }
    private var heroCornerRadius: CGFloat { isSingleRepo ? 16 : 22 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: sectionSpacing) {
                GradientHeroBanner(accentIndex: accentIndex, cornerRadius: heroCornerRadius) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(titleText)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(subtitleText)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.84))
                        }
                        Spacer()
                        Button {
                            Task {
                                if let onRefresh {
                                    await onRefresh()
                                } else {
                                    await store.loadGlobalStats(force: true)
                                }
                            }
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(isLoading ? lang.t("统计中...", "Calculating...") : lang.t("刷新数据", "Refresh"))
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13.5)
                            .frame(height: 32)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(isRefreshHovered ? 0.28 : 0.18))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(isRefreshHovered ? 0.48 : 0.30), lineWidth: 1)
                                    }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading)
                        .opacity(isLoading ? 0.65 : 1)
                        .onHover { isRefreshHovered = $0 }
                    }
                } content: {
                    HStack(spacing: 12) {
                        HeroKPITile(
                            title: lang.t("近一年总提交", "Commits (Past Year)"),
                            value: "\(stats?.totalCommits ?? 0)",
                            subtitle: lang.t("活跃 \(stats?.activeDays ?? 0) 天", "\(stats?.activeDays ?? 0) active days")
                        )
                        HeroKPITile(
                            title: lang.t("当前连续提交", "Current Streak"),
                            value: "\(stats?.currentStreak ?? 0)",
                            subtitle: lang.t("天", "days")
                        )
                        HeroKPITile(
                            title: lang.t("最长连续提交", "Longest Streak"),
                            value: "\(stats?.longestStreak ?? 0)",
                            subtitle: lang.t("天", "days")
                        )
                        HeroKPITile(
                            title: lang.t("近 7 天 / 今日", "Last 7 Days / Today"),
                            value: "\(stats?.weekCommits ?? 0)",
                            subtitle: lang.t("今日 +\(stats?.todayCommits ?? 0)", "Today +\(stats?.todayCommits ?? 0)")
                        )
                    }
                }

                // Full-width Heatmap Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(lang.t("年度提交热力图（52 周）", "Yearly Commit Heatmap (52 Weeks)"), systemImage: "square.grid.3x3.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                        Spacer()
                        if isLoading {
                            ProgressView().controlSize(.small)
                        }
                    }

                    if let stats, !stats.weeks.isEmpty {
                        ContributionHeatmapView(weeks: stats.weeks, compact: false, scrollTracker: scrollTracker) { day in
                            selectedDay = day
                        }
                    } else if !isLoading {
                        Text(lang.t("暂无提交记录可展示", "No commits to display"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else {
                        ProgressView(lang.t("正在分析 Git 提交日志...", "Analyzing Git commit history..."))
                            .frame(maxWidth: .infinity, minHeight: 110)
                    }

                    if let day = selectedDay {
                        Divider().padding(.vertical, 4)
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(DateDisplay.fullDateString(from: day.date, language: lang))
                                    .font(.system(size: 12.5, weight: .bold))
                                Text(day.count == 0 ? lang.t("当天没有提交记录", "No commits on this day") : lang.t("共 \(day.count) 次提交", "\(day.count) commits"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !day.repoBreakdown.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(day.repoBreakdown.sorted(by: { $0.value > $1.value }), id: \.key) { name, count in
                                        StatusBadgePill(text: "\(name) · \(count)", tint: GitXTheme.accentColor(for: SavedRepository.stableAccentIndex(for: name)))
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .glassCard(cornerRadius: cardCornerRadius, padding: 18, shadowStyle: .lightweight())

                if let stats {
                    HStack(alignment: .top, spacing: isSingleRepo ? 12 : 16) {
                        // Weekly Trend Chart (Swift Charts)
                        VStack(alignment: .leading, spacing: 12) {
                            Label(lang.t("近 12 周提交趋势", "12-Week Commit Trend"), systemImage: "chart.bar.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Chart(stats.weeklyTrend) { point in
                                BarMark(
                                    x: .value(lang.t("周", "Week"), point.label),
                                    y: .value(lang.t("提交数", "Commits"), point.count)
                                )
                                .foregroundStyle(GitXTheme.accentGradient(for: accentIndex))
                                .cornerRadius(6)
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading)
                            }
                            .frame(height: 210)
                            .drawingGroup()
                        }
                        .glassCard(cornerRadius: cardCornerRadius, padding: 18, shadowStyle: .lightweight())
                        .frame(maxWidth: .infinity)

                        // Right Card: Global Repo Distribution OR Single Repo Authors
                        switch mode {
                        case .global:
                            VStack(alignment: .leading, spacing: 12) {
                                Label(lang.t("项目提交占比排行", "Repository Breakdown"), systemImage: "square.stack.3d.up.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                if stats.repoActivity.isEmpty {
                                    Text(lang.t("暂无活跃仓库数据", "No active repository data"))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, minHeight: 160)
                                } else {
                                    VStack(spacing: 10) {
                                        ForEach(stats.repoActivity.prefix(8)) { item in
                                            HStack(spacing: 10) {
                                                RepoAvatarBadge(name: item.name, accentIndex: item.accentIndex, size: 22, cornerRadius: 6, showShadow: false, imagePath: store.iconPath(forRepoId: item.id))
                                                VStack(alignment: .leading, spacing: 3) {
                                                    HStack {
                                                        Text(item.name)
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .lineLimit(1)
                                                        Spacer()
                                                        Text(lang.t("\(item.commitCount) 次 (\(Int(item.share * 100))%)", "\(item.commitCount) (\(Int(item.share * 100))%)"))
                                                            .font(.system(size: 11, weight: .medium, design: .rounded))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    StatsProgressBar(
                                                        progress: item.share,
                                                        accentIndex: item.accentIndex
                                                    )
                                                }
                                            }
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                session.selectedDestination = .repository(item.id)
                                            }
                                        }
                                    }
                                }
                            }
                            .glassCard(cornerRadius: cardCornerRadius, padding: 18, shadowStyle: .lightweight())
                            .frame(maxWidth: .infinity)

                        case .singleRepo:
                            VStack(alignment: .leading, spacing: 12) {
                                Label(lang.t("贡献者分布", "Contributors"), systemImage: "person.2.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                if stats.authors.isEmpty {
                                    Text(lang.t("暂无贡献者数据", "No contributor data"))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, minHeight: 160)
                                } else {
                                    VStack(spacing: 10) {
                                        ForEach(stats.authors) { author in
                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack {
                                                    Text(author.name)
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .lineLimit(1)
                                                    Spacer()
                                                    Text(lang.t("\(author.commitCount) 次 (\(Int(author.share * 100))%)", "\(author.commitCount) (\(Int(author.share * 100))%)"))
                                                        .font(.system(size: 11, design: .rounded))
                                                        .foregroundStyle(.secondary)
                                                }
                                                StatsProgressBar(
                                                    progress: author.share,
                                                    accentIndex: accentIndex
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            .glassCard(cornerRadius: cardCornerRadius, padding: 18, shadowStyle: .lightweight())
                            .frame(maxWidth: .infinity)
                        }
                    }

                    // Hot files card for single-repo view
                    if case .singleRepo = mode, !stats.hotFiles.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(lang.t("高频修改文件（热点排行）", "Frequently Changed Files (Hotspots)"), systemImage: "flame")
                                .font(.system(size: 14, weight: .semibold))
                            let maxCount = max(1, stats.hotFiles.first?.changeCount ?? 1)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10)], spacing: 8) {
                                ForEach(stats.hotFiles) { file in
                                    HStack(spacing: 8) {
                                        Text(file.path)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text("\(file.changeCount)")
                                            .font(.system(size: 11, weight: .bold, design: .rounded))
                                            .foregroundStyle(GitXTheme.accentColor(for: accentIndex))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(GitXTheme.accentColor(for: accentIndex).opacity(0.14), in: Capsule())
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background {
                                        HotFileProgressBackground(
                                            progress: CGFloat(file.changeCount) / CGFloat(maxCount),
                                            tint: GitXTheme.accentColor(for: accentIndex)
                                        )
                                    }
                                }
                            }
                        }
                        .glassCard(cornerRadius: cardCornerRadius, padding: 18, shadowStyle: .lightweight())
                    }
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, modeBottomPadding)
        }
        .onScrollPhaseChange { _, newPhase in
            scrollTracker.setScrolling(newPhase != .idle)
        }
        .onDisappear { scrollTracker.setScrolling(false) }
        .task {
            if case .global = mode, store.globalStats == nil {
                await store.loadGlobalStats()
            }
        }
    }

    private var modeBottomPadding: CGFloat {
        switch mode {
        case .global: return 92
        case .singleRepo: return 14
        }
    }
}

private struct StatsProgressBar: View {
    let progress: Double
    let accentIndex: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let trackRect = CGRect(origin: .zero, size: size)
            let radius = size.height / 2
            context.fill(
                Path(roundedRect: trackRect, cornerRadius: radius),
                with: .color(GitXTheme.subtleFill(scheme: scheme))
            )
            let clamped = min(1.0, max(0.0, progress))
            let fillWidth = max(4, size.width * clamped)
            let fillRect = CGRect(x: 0, y: 0, width: fillWidth, height: size.height)
            let pair = GitXTheme.accentPairs[abs(accentIndex) % GitXTheme.accentPairs.count]
            context.fill(
                Path(roundedRect: fillRect, cornerRadius: radius),
                with: .linearGradient(
                    Gradient(colors: [pair.start, pair.end]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: fillWidth, y: size.height)
                )
            )
        }
        .frame(height: 6)
    }
}

private struct HotFileProgressBackground: View {
    let progress: CGFloat
    let tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let fullRect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(roundedRect: fullRect, cornerRadius: 9, style: .continuous),
                with: .color(GitXTheme.subtleFill(scheme: scheme))
            )
            let fillWidth = size.width * min(1, max(0, progress))
            if fillWidth > 0 {
                let fillRect = CGRect(x: 0, y: 0, width: fillWidth, height: size.height)
                context.fill(
                    Path(roundedRect: fillRect, cornerRadius: 9, style: .continuous),
                    with: .color(tint.opacity(0.08))
                )
            }
        }
    }
}
