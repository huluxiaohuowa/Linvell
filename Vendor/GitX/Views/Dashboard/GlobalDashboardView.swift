import SwiftUI

struct GlobalDashboardView: View {
    let scrollTracker: ScrollActivityTracker
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private let columns = [
        GridItem(.adaptive(minimum: 270, maximum: 400), spacing: 14)
    ]

    var body: some View {
        @Bindable var bindableStore = store
        let snapshot = store.dashboardSnapshot
        let summaries = store.statusSummaries

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero Banner
                GradientHeroBanner(accentIndex: 2) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(lang.t("今天", "Today"))
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text(DateDisplay.fullDateString(from: Date(), language: lang))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.2), in: Capsule())
                            }
                            Text(store.isBatchFetching ? store.batchProgressText : lang.t("统一掌控全部仓库状态、批量同步与年度提交脉络", "Track all repositories, batch sync, and yearly commit activity"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.84))
                        }

                        Spacer()

                        // Hero Quick Action Pills
                        HStack(spacing: 8) {
                            heroActionButton(
                                title: store.isBatchFetching ? lang.t("抓取中...", "Fetching...") : lang.t("全部 Fetch", "Fetch All"),
                                icon: "arrow.triangle.2.circlepath",
                                highlighted: true,
                                disabled: store.isBatchFetching
                            ) {
                                Task { await store.fetchAllRepositories() }
                            }

                            if snapshot.missingCount > 0 {
                                heroActionButton(
                                    title: lang.t("清理失效 (\(snapshot.missingCount))", "Clean Missing (\(snapshot.missingCount))"),
                                    icon: "trash",
                                    highlighted: false
                                ) {
                                    store.cleanupMissingRepositories()
                                }
                            }

                            if store.sshRoute == nil && SourcetreeImporter.canImport() {
                                heroActionButton(
                                    title: lang.t("导入 Sourcetree", "Import Sourcetree"),
                                    icon: "square.and.arrow.down.on.square",
                                    highlighted: false
                                ) {
                                    store.showSourcetreeImportSheet = true
                                }
                            }

                            heroActionButton(
                                title: lang.t("扫描目录", "Scan Folder"),
                                icon: "doc.text.magnifyingglass",
                                highlighted: false
                            ) {
                                store.showScanSheet = true
                            }
                        }
                    }
                } content: {
                    HStack(spacing: 12) {
                        HeroKPITile(
                            title: lang.t("全部仓库", "All Repositories"),
                            value: "\(snapshot.totalCount)",
                            subtitle: snapshot.missingCount > 0 ? lang.t("\(snapshot.missingCount) 个失效", "\(snapshot.missingCount) missing") : lang.t("全部正常", "All healthy")
                        )
                        HeroKPITile(
                            title: lang.t("有未提交改动", "Uncommitted Changes"),
                            value: "\(snapshot.dirtyCount)",
                            subtitle: snapshot.dirtyCount > 0 ? lang.t("待整理提交", "Pending commit") : lang.t("工作区干净", "Clean working tree")
                        )
                        HeroKPITile(
                            title: lang.t("待推送提交", "Unpushed Commits"),
                            value: "\(snapshot.unpushedCount)",
                            subtitle: snapshot.unpushedCount > 0 ? lang.t("领先远端", "Ahead of remote") : lang.t("已同步", "Synced")
                        )
                        HeroKPITile(
                            title: lang.t("今日提交", "Commits Today"),
                            value: "\(store.globalStats?.todayCommits ?? 0)",
                            subtitle: lang.t("连续 \(store.globalStats?.currentStreak ?? 0) 天", "\(store.globalStats?.currentStreak ?? 0)d streak")
                        )
                    }
                }

                // Compact Cross-Repo Heatmap Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: "flame.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color(hex: 0x39B87A))
                            Text(lang.t("跨仓库提交热力图", "Cross-Repo Commit Heatmap"))
                                .font(.system(size: 14, weight: .semibold))
                            if let stats = store.globalStats {
                                Text(lang.t("近一年共 \(stats.totalCommits) 次提交 · 活跃 \(stats.activeDays) 天", "\(stats.totalCommits) commits · \(stats.activeDays) active days in past year"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                session.selectedDestination = .globalStats
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(lang.t("查看完整统计", "Full Stats"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(Color(hex: 0x1E8E62))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(hex: 0x39B87A).opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if store.isLoadingGlobalStats && store.globalStats == nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(lang.t("正在汇总跨仓库提交记录...", "Aggregating commits across repositories..."))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 92)
                    } else if let stats = store.globalStats, !stats.weeks.isEmpty {
                        ContributionHeatmapView(weeks: stats.weeks, compact: true, scrollTracker: scrollTracker)
                    } else {
                        Text(lang.t("添加仓库后将自动生成跨仓库年度提交热力图", "Add repositories to generate a cross-repo yearly commit heatmap"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                }
                .glassCard(cornerRadius: 20, padding: 16, shadowStyle: .lightweight())

                // Filter bar + view toggle + search
                HStack(spacing: 12) {
                    GlassPillSegmentedControl(
                        options: RepoFilter.allCases,
                        selection: $bindableStore.activeFilter,
                        label: { "\($0.title(in: lang)) (\(snapshot.count(for: $0)))" }
                    )

                    Spacer()

                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField(lang.t("搜索仓库名称或路径...", "Search repository name or path..."), text: $bindableStore.searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .frame(width: 220)
                        if !store.searchText.isEmpty {
                            Button {
                                store.searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .background {
                        Capsule(style: .continuous)
                            .fill(GitXTheme.cardSurface(scheme: scheme))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                            }
                    }

                    GlassCircleIconButton(
                        symbol: store.settings.showCompactDashboard ? "square.grid.2x2" : "list.bullet",
                        size: 34,
                        iconSize: 13,
                        useCardSurface: true,
                        help: store.settings.showCompactDashboard ? lang.t("切换为卡片网格", "Switch to Card Grid") : lang.t("切换为紧凑列表", "Switch to Compact List")
                    ) {
                        store.settings.showCompactDashboard.toggle()
                        store.saveSettings()
                    }
                }

                // Repository Cards or Compact List
                if snapshot.totalCount == 0 {
                    emptyOnboardingCard
                } else if snapshot.filtered.isEmpty {
                    Text(lang.t("当前筛选条件下没有匹配的仓库", "No repositories match the current filter"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .glassCard(shadowStyle: .lightweight())
                } else if store.settings.showCompactDashboard {
                    LazyVStack(spacing: 8) {
                        ForEach(snapshot.filtered) { repo in
                            DashboardCompactRepoRow(
                                repo: repo,
                                summary: summaries[repo.id],
                                iconPath: store.iconPath(for: repo),
                                scrollTracker: scrollTracker
                            )
                        }
                    }
                    .glassCard(cornerRadius: 20, padding: 10, shadowStyle: .lightweight())
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(snapshot.filtered) { repo in
                            DashboardRepoCardView(
                                repo: repo,
                                summary: summaries[repo.id],
                                iconPath: store.iconPath(for: repo),
                                scrollTracker: scrollTracker
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 92) // Safe space for floating dock
        }
        .onScrollPhaseChange { _, newPhase in
            scrollTracker.setScrolling(newPhase != .idle)
        }
        .onDisappear { scrollTracker.setScrolling(false) }
    }

    private var emptyOnboardingCard: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(GitXTheme.accentGradient(for: 1))
                    .frame(width: 58, height: 58)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
            }
            Text(lang.t("欢迎使用 GitX", "Welcome to GitX"))
                .font(.system(size: 19, weight: .bold, design: .rounded))
            Text(store.sshRoute?.remote.host ?? lang.t("你可以一键导入 Sourcetree 里现有的项目分组，也可以扫描代码目录或手动添加仓库。", "Import your existing Sourcetree groups in one click, scan a code folder, or add local repositories manually."))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 12) {
                if store.sshRoute == nil && SourcetreeImporter.canImport() {
                    Button {
                        store.showSourcetreeImportSheet = true
                    } label: {
                        Label(lang.t("一键导入 Sourcetree 仓库", "Import Sourcetree Repos"), systemImage: "square.and.arrow.down.on.square")
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 1, size: .large))
                }
                Button {
                    store.showScanSheet = true
                } label: {
                    Label(lang.t("扫描文件夹", "Scan Folder"), systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .large))
                Button {
                    store.addLocalRepositoryPanel()
                } label: {
                    Label(lang.t("添加仓库", "Add Repository"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .large))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .glassCard(cornerRadius: 22, padding: 24, shadowStyle: .lightweight())
    }

    private func heroActionButton(
        title: String,
        icon: String,
        highlighted: Bool,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HeroActionPillButton(
            title: title,
            icon: icon,
            highlighted: highlighted,
            disabled: disabled,
            action: action
        )
    }
}

private struct DashboardRepoCardView: View {
    let repo: SavedRepository
    let summary: RepositoryStatusSummary?
    let iconPath: String?
    let scrollTracker: ScrollActivityTracker
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var hover = DashboardCardHover()

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 11) {
                RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 42, cornerRadius: 11.5, showShadow: false, imagePath: iconPath)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(repo.name)
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if repo.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(GitXTheme.accentColor(for: repo.accentIndex))
                        }
                    }
                    Text(repo.abbreviatedPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                if summary?.isMissing == true {
                    StatusBadgePill(text: lang.t("已失效", "Missing"), icon: "exclamationmark.triangle.fill", tint: Color(hex: 0xF59E0B), filled: true)
                } else if let summary {
                    StatusBadgePill(text: summary.currentBranch, icon: "arrow.triangle.branch", tint: GitXTheme.accentColor(for: repo.accentIndex))
                }
            }

            if let summary, !summary.isMissing {
                Text(summary.lastCommitSubject ?? lang.t("暂无提交记录", "No commits yet"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if summary.conflictedCount > 0 {
                        StatusBadgePill(text: lang.t("冲突 \(summary.conflictedCount)", "\(summary.conflictedCount) conflicts"), tint: Color(hex: 0xEF4444), filled: true)
                    }
                    if summary.totalDirtyCount > 0 {
                        StatusBadgePill(text: lang.t("改动 \(summary.totalDirtyCount)", "\(summary.totalDirtyCount) dirty"), tint: Color(hex: 0xF06A4E))
                    } else {
                        StatusBadgePill(text: lang.t("工作区干净", "Clean"), icon: "checkmark", tint: Color(hex: 0x10B981))
                    }
                    if summary.aheadCount > 0 {
                        StatusBadgePill(text: "↑\(summary.aheadCount)", tint: Color(hex: 0x3B82F6))
                    }
                    if summary.behindCount > 0 {
                        StatusBadgePill(text: "↓\(summary.behindCount)", tint: Color(hex: 0x8B5CF6))
                    }
                    Spacer()
                    Text(DateDisplay.relativeString(from: summary.lastCommitDate, language: lang))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            } else {
                HStack {
                    Text(lang.t("目录已移动或被删除", "Directory moved or deleted"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0xD97706))
                    Spacer()
                    Button(lang.t("移除记录", "Remove")) {
                        store.removeRepository(repo.id)
                    }
                    .buttonStyle(GlassDestructiveButtonStyle(size: .compact))
                }
            }
        }
        .glassCard(cornerRadius: 18, padding: 16, shadowStyle: .lightweight(radius: 6))
        .scaleEffect(hover.isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: hover.isHovered)
        .onHover { scrollTracker.setPointer(inside: $0, card: hover) }
        .onDisappear { scrollTracker.setPointer(inside: false, card: hover) }
        .onTapGesture {
            session.selectedDestination = .repository(repo.id)
        }
        .glassActions {
            Button(lang.t("设置项目图标...", "Set Project Icon..."), systemImage: "photo") {
                store.chooseRepositoryIconPanel(for: repo.id)
            }
            if repo.iconFileName != nil {
                Button(lang.t("恢复默认图标", "Reset to Default Icon"), systemImage: "arrow.counterclockwise") {
                    store.resetRepositoryIcon(for: repo.id)
                }
            }
            Divider()
            Button(store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程目录","Open Remote Folder"), systemImage: "folder") {
                store.openInFinder(repo)
            }
            RepositoryExternalAppActions(store: store, path: repo.path)
            Divider()
            Button(lang.t("从列表移除", "Remove from List"), systemImage: "minus.circle", role: .destructive) {
                store.removeRepository(repo.id)
            }
        }
        .overlay(alignment: .topTrailing) {
            if hover.isHovered && summary?.isMissing != true {
                HStack(spacing: 4) {
                    quickIcon("arrow.down.circle", help: "Fetch") {
                        Task { await store.fetchSingleRepository(repo) }
                    }
                    quickIcon("folder", help: store.sshRoute?.remote.host ?? "Finder") {
                        store.openInFinder(repo)
                    }
                    if store.installedRepositoryApps.contains(where: { $0.app == .terminal }) {
                        quickIcon("terminal", help: lang.t("终端", "Terminal")) {
                            store.openInTerminal(repo)
                        }
                    }
                }
                .padding(4)
                .background(
                    scheme == .dark ? Color(hex: 0x1E2433).opacity(0.95) : Color.white.opacity(0.95),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                }
                .padding(8)
                .transition(.opacity)
            }
        }
    }

    private func quickIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct HeroActionPillButton: View {
    let title: String
    let icon: String
    let highlighted: Bool
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5.5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(highlighted ? Color(hex: 0xC2410C) : Color.white)
            .padding(.horizontal, 13.5)
            .frame(height: 32)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        highlighted
                            ? Color.white.opacity(isHovered ? 0.94 : 1.0)
                            : Color.white.opacity(isHovered ? 0.28 : 0.18)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(highlighted ? 0 : (isHovered ? 0.48 : 0.30)), lineWidth: 1)
                    }
                    .shadow(color: highlighted ? Color.black.opacity(isHovered ? 0.14 : 0.08) : .clear, radius: 6, x: 0, y: 2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.65 : 1)
        .onHover { isHovered = $0 }
    }
}

private struct DashboardCompactRepoRow: View {
    let repo: SavedRepository
    let summary: RepositoryStatusSummary?
    let iconPath: String?
    let scrollTracker: ScrollActivityTracker
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var hover = DashboardCardHover()

    var body: some View {
        HStack(spacing: 12) {
            RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 32, cornerRadius: 8.5, showShadow: false, imagePath: iconPath)
            Text(repo.name)
                .font(.system(size: 13.5, weight: .semibold))
                .frame(width: 170, alignment: .leading)
                .lineLimit(1)
            if let summary, !summary.isMissing {
                StatusBadgePill(text: summary.currentBranch, icon: "arrow.triangle.branch", tint: GitXTheme.accentColor(for: repo.accentIndex))
                Text(summary.lastCommitSubject ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if summary.totalDirtyCount > 0 {
                    StatusBadgePill(text: lang.t("改动 \(summary.totalDirtyCount)", "\(summary.totalDirtyCount) dirty"), tint: Color(hex: 0xF06A4E))
                }
                if summary.aheadCount > 0 {
                    StatusBadgePill(text: "↑\(summary.aheadCount)", tint: Color(hex: 0x3B82F6))
                }
                Text(DateDisplay.relativeString(from: summary.lastCommitDate, language: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(width: 72, alignment: .trailing)
            } else {
                StatusBadgePill(text: lang.t("已失效", "Missing"), tint: Color(hex: 0xF59E0B), filled: true)
                Spacer()
                Button(lang.t("移除", "Remove")) { store.removeRepository(repo.id) }
                    .buttonStyle(GlassDestructiveButtonStyle(size: .compact))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5)
        .background(
            hover.isHovered ? GitXTheme.subtleFill(scheme: scheme) : GitXTheme.subtleFill(scheme: scheme).opacity(0.45),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            if hover.isHovered {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onHover { scrollTracker.setPointer(inside: $0, card: hover) }
        .onDisappear { scrollTracker.setPointer(inside: false, card: hover) }
        .onTapGesture {
            session.selectedDestination = .repository(repo.id)
        }
        .glassActions {
            Button(lang.t("设置项目图标...", "Set Project Icon..."), systemImage: "photo") {
                store.chooseRepositoryIconPanel(for: repo.id)
            }
            if repo.iconFileName != nil {
                Button(lang.t("恢复默认图标", "Reset to Default Icon"), systemImage: "arrow.counterclockwise") {
                    store.resetRepositoryIcon(for: repo.id)
                }
            }
            Divider()
            Button(lang.t("从列表移除", "Remove from List"), systemImage: "minus.circle", role: .destructive) {
                store.removeRepository(repo.id)
            }
        }
    }
}
