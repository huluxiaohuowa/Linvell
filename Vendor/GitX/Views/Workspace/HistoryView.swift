import SwiftUI

struct HistoryView: View {
    @Bindable var model: RepositoryWorkspaceModel
    var leadingInset: CGFloat = 16
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var confirmDialog: GlassConfirmDialogData?
    @State private var hoveredInlineDropListId: UUID?
    @State private var hoveredInlineDropUnversioned = false

    private let rowHeight: CGFloat = 34
    private let laneSpacing: CGFloat = 14

    private enum BranchScopeOption: String, CaseIterable, Identifiable {
        case all = "所有分支"
        case current = "当前分支"
        var id: String { rawValue }
        func title(in lang: AppLanguage) -> String {
            switch self {
            case .all: return lang.t("所有分支", "All Branches")
            case .current: return lang.t("当前分支", "Current Branch")
            }
        }
    }

    var body: some View {
        GeometryReader { historyGeo in
            let historyWidth = max(1, historyGeo.size.width)
            let isCompact = WorkspaceLayoutMetrics.isHistoryCompact(for: historyWidth)
            let pillSize: GlassPillSize = isCompact ? .compact : .medium
            let commitColWidth: CGFloat = isCompact ? 64 : 78
            let authorColWidth: CGFloat = isCompact ? 82 : 110
            let dateColWidth: CGFloat = isCompact ? 64 : 84

            GlassSplitView(
                axis: .vertical,
                sizing: .proportional(defaultFraction: 0.56),
                minFirst: 200,
                minSecond: 200,
                spacing: 12,
                focus: model.historyLayout.focus,
                preferredSize: $model.historyLayout.graphFraction,
                accentColor: GitXTheme.editor.accent
            ) {
                // Top: Commit Graph Card (integrated filter toolbar + column header + graph table)
                VStack(spacing: 0) {
                    // Integrated filter & search bar inside the Commit Graph card
                    HStack(spacing: isCompact ? 6 : 8) {
                        GlassPillSegmentedControl(
                            options: BranchScopeOption.allCases,
                            selection: Binding(
                                get: { model.historyAllBranches ? .all : .current },
                                set: { option in
                                    let next = (option == .all)
                                    if model.historyAllBranches != next {
                                        model.historyAllBranches = next
                                        Task { await model.loadHistory(reset: true) }
                                    }
                                }
                            ),
                            label: { $0.title(in: lang) },
                            size: pillSize
                        )

                        GlassFilterTogglePill(
                            title: lang.t("显示远程", "Show Remotes"),
                            icon: "cloud",
                            isOn: $model.historyIncludeRemotes,
                            size: pillSize
                        )
                        .onChange(of: model.historyIncludeRemotes) { _, _ in
                            Task { await model.loadHistory(reset: true) }
                        }

                        GlassFilterTogglePill(
                            title: lang.t("拓扑排序", "Topo Order"),
                            icon: "point.3.connected.trianglepath.dotted",
                            isOn: $model.historyTopoOrder,
                            size: pillSize
                        )
                        .onChange(of: model.historyTopoOrder) { _, _ in
                            Task { await model.loadHistory(reset: true) }
                        }

                        Button {
                            model.openDefaultCompare()
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: isCompact ? 10 : 10.5, weight: .semibold))
                                if !isCompact { Text(lang.t("对比", "Compare")) }
                            }
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .medium))
                        .fixedSize()
                        .accessibilityLabel(lang.t("对比", "Compare"))
                        .help(lang.t("打开版本对比（也可按住 ⌘ 点选两条提交快速对比）", "Compare revisions (or ⌘-click two commits to compare inline)"))

                        Button {
                            model.showReflogSheet = true
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: "clock.arrow.2.circlepath")
                                    .font(.system(size: isCompact ? 10 : 10.5, weight: .semibold))
                                if !isCompact { Text(lang.t("恢复", "Reflog")) }
                            }
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .medium))
                        .fixedSize()
                        .accessibilityLabel(lang.t("操作历史与恢复 (Reflog)", "Operation History & Recovery (Reflog)"))
                        .help(lang.t("打开 Reflog 操作历史与恢复", "Open Reflog recovery history"))

                        Spacer(minLength: 4)

                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            TextField(lang.t("搜索提交信息...", "Search commit messages..."), text: $model.historySearchQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: isCompact ? 11.5 : 12))
                                .frame(minWidth: 72, idealWidth: isCompact ? 120 : 190, maxWidth: 230)
                                .onSubmit {
                                    Task { await model.loadHistory(reset: true) }
                                }
                            if !model.historySearchQuery.isEmpty {
                                Button {
                                    model.historySearchQuery = ""
                                    Task { await model.loadHistory(reset: true) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: pillSize.toggleHeight)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
                        .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    GlassHairlineDivider()

                    // Header row
                    HStack(spacing: 0) {
                        Text(lang.t("图表", "Graph"))
                            .frame(width: graphColumnWidth, alignment: .leading)
                            .padding(.leading, 12)
                        Text(lang.t("描述与分支", "Description & Refs"))
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        Text(lang.t("提交", "Commit"))
                            .frame(width: commitColWidth, alignment: .leading)
                        Text(lang.t("作者", "Author"))
                            .frame(width: authorColWidth, alignment: .leading)
                        Text(lang.t("时间", "Date"))
                            .frame(width: dateColWidth, alignment: .trailing)
                            .padding(.trailing, 14)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.65))

                    GlassHairlineDivider()

                    if let commit = model.locatedCommitOutsideGraph {
                        HStack(spacing: 6) {
                            Image(systemName: "scope")
                            Text(commit.shortHash).monospaced()
                            Text(commit.subject).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(lang.t("不在当前列表中", "Outside current list"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: rowHeight)
                        .background(GitXTheme.editor.accent.opacity(0.12))
                    }
                    if model.isLoadingHistory && model.graphRows.isEmpty {
                        ProgressView(lang.t("正在加载提交历史...", "Loading commit history..."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.graphRows.isEmpty {
                        Text(lang.t("没有找到匹配的提交记录", "No matching commits found"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        HistoryGraphScrollView(jump: model.locatedCommitOutsideGraph == nil ? model.historyJump : nil) {
                            LazyVStack(spacing: 0) {
                                // Virtual top row for uncommitted workspace changes (no tab switch needed)
                                if !model.changes.isEmpty {
                                    uncommittedTopRow(
                                        commitColWidth: commitColWidth,
                                        authorColWidth: authorColWidth,
                                        dateColWidth: dateColWidth
                                    )
                                    Divider().padding(.leading, graphColumnWidth + 12)
                                }

                                ForEach(model.graphRows) { row in
                                    commitRow(
                                        row,
                                        commitColWidth: commitColWidth,
                                        authorColWidth: authorColWidth,
                                        dateColWidth: dateColWidth
                                    )
                                }
                                if model.hasMoreCommits {
                                    Button {
                                        Task { await model.loadHistory(reset: false) }
                                    } label: {
                                        HStack(spacing: 6) {
                                            if model.isLoadingHistory {
                                                ProgressView().controlSize(.mini)
                                            }
                                            Text(lang.t("加载更多提交...", "Load More Commits..."))
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        .padding(.vertical, 10)
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(GitXTheme.editor.accent)
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }
                .glassCard(cornerRadius: 16, padding: 0)
            } second: {
                if let placeholder = model.historyDetailPlaceholder {
                    emptyDetailPane(placeholder)
                } else {
                    commitDetailPane
                }
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, 16)
            .padding(.bottom, 14)
            .frame(width: historyWidth, height: max(1, historyGeo.size.height), alignment: .topLeading)
        }
        .task {
            await model.loadHistoryIfNeeded()
        }
        .sheet(item: $confirmDialog) { data in
            GlassConfirmSheet(data: data)
        }
        .task(id: model.repository.id) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                if NSApp?.isActive != false && !model.commits.isEmpty {
                    model.rebuildLocalizedRelativeDates(for: lang)
                }
            }
        }
    }

    private var graphColumnWidth: CGFloat {
        max(56, CGFloat(model.maxLanesOverall) * laneSpacing + 18)
    }

    private func commitRow(
        _ row: CommitGraphRow,
        commitColWidth: CGFloat,
        authorColWidth: CGFloat,
        dateColWidth: CGFloat
    ) -> some View {
        let isBase = model.isComparingTwoCommits && model.comparedCommitBase?.hash == row.commit.hash
        let isTarget = model.isComparingTwoCommits && model.comparedCommitTarget?.hash == row.commit.hash
        let isSelected = model.isComparingTwoCommits
            ? (isBase || isTarget)
            : (model.selectedCommit?.hash == row.commit.hash)
        let rowAccent: Color = isBase
            ? Color(hex: 0x8B5CF6)
            : GitXTheme.editor.accent

        return HistoryCommitRowHoverWrapper(
            isSelected: isSelected,
            accentColor: rowAccent
        ) {
            HStack(spacing: 0) {
            // Graph Canvas
            Canvas { context, size in
                let midY = size.height / 2
                func xFor(_ lane: Int) -> CGFloat {
                    10 + CGFloat(lane) * laneSpacing
                }

                // Pass-through vertical lines
                for edge in row.passThroughEdges {
                    let x = xFor(edge.fromLane)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(path, with: .color(GitXTheme.graphLaneColor(edge.colorIndex)), lineWidth: 2)
                }

                // Incoming curves (top -> node)
                for edge in row.incomingEdges {
                    let fromX = xFor(edge.fromLane)
                    let toX = xFor(edge.toLane)
                    var path = Path()
                    path.move(to: CGPoint(x: fromX, y: 0))
                    if edge.fromLane == edge.toLane {
                        path.addLine(to: CGPoint(x: toX, y: midY))
                    } else {
                        path.addCurve(
                            to: CGPoint(x: toX, y: midY),
                            control1: CGPoint(x: fromX, y: midY * 0.55),
                            control2: CGPoint(x: toX, y: midY * 0.45)
                        )
                    }
                    context.stroke(path, with: .color(GitXTheme.graphLaneColor(edge.colorIndex)), lineWidth: 2)
                }

                // Outgoing curves (node -> bottom)
                for edge in row.outgoingEdges {
                    let fromX = xFor(edge.fromLane)
                    let toX = xFor(edge.toLane)
                    var path = Path()
                    path.move(to: CGPoint(x: fromX, y: midY))
                    if edge.fromLane == edge.toLane {
                        path.addLine(to: CGPoint(x: toX, y: size.height))
                    } else {
                        path.addCurve(
                            to: CGPoint(x: toX, y: size.height),
                            control1: CGPoint(x: fromX, y: midY + (size.height - midY) * 0.45),
                            control2: CGPoint(x: toX, y: midY + (size.height - midY) * 0.55)
                        )
                    }
                    context.stroke(path, with: .color(GitXTheme.graphLaneColor(edge.colorIndex)), lineWidth: 2)
                }

                // Commit Node Dot
                let cx = xFor(row.lane)
                let dotRadius: CGFloat = row.commit.refs.isEmpty ? 3.6 : 4.8
                let dotRect = CGRect(x: cx - dotRadius, y: midY - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                context.fill(Path(ellipseIn: dotRect), with: .color(GitXTheme.graphLaneColor(row.colorIndex)))
                if !row.commit.refs.isEmpty || row.commit.isMerge {
                    context.stroke(Path(ellipseIn: dotRect), with: .color(scheme == .dark ? Color(hex: 0x181B24) : .white), lineWidth: 1.5)
                }
            }
            .frame(width: graphColumnWidth, height: rowHeight)
            .padding(.leading, 12)

            // Refs + Subject
            HStack(spacing: 5) {
                if isBase {
                    StatusBadgePill(text: lang.t("基准", "Base"), tint: Color(hex: 0x8B5CF6), filled: true)
                } else if isTarget {
                    StatusBadgePill(text: lang.t("对比", "Target"), tint: GitXTheme.editor.accent, filled: true)
                }
                ForEach(row.commit.refs.prefix(4)) { ref in
                    refBadge(ref)
                }
                Text(row.commit.subject)
                    .font(.system(size: 12, weight: row.commit.refs.contains(where: { $0.kind == .head }) ? .bold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Text(row.commit.shortHash)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: commitColWidth, alignment: .leading)

            Text(row.commit.authorName)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: authorColWidth, alignment: .leading)

            Text(model.relativeDate(for: row.commit))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(width: dateColWidth, alignment: .trailing)
                .padding(.trailing, 14)
        }
        }
        .frame(height: rowHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            let isDoubleClick = (NSApp.currentEvent?.clickCount ?? 1) >= 2
            if NSEvent.modifierFlags.contains(.command) {
                model.toggleSecondCommitForComparison(row.commit)
                if model.isComparingTwoCommits && model.historyLayout.focus == .firstOnly {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        model.historyLayout.focus = .both
                    }
                }
            } else {
                model.selectCommit(row.commit)
                if isDoubleClick && model.historyLayout.focus == .firstOnly {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        model.historyLayout.focus = .both
                    }
                }
            }
        }
        .glassActions {
            Button(lang.t("复制 Commit Hash", "Copy Commit Hash"), systemImage: "number") {
                model.copyToClipboard(row.commit.hash, label: lang.t("已复制 \(row.commit.shortHash)", "Copied \(row.commit.shortHash)"))
            }
            Button(lang.t("复制提交信息", "Copy Commit Message"), systemImage: "doc.on.doc") {
                model.copyToClipboard(row.commit.subject, label: lang.t("已复制提交说明", "Copied commit message"))
            }
            Divider()
            GlassSubmenu(lang.t("版本对比", "Compare"), icon: "arrow.triangle.branch") {
                Button(lang.t("与当前分支 (HEAD) 对比", "Compare with HEAD"), systemImage: "arrow.left.arrow.right") {
                    model.openCompare(
                        base: .commit(row.commit),
                        target: .head(branchName: model.statusSummary.currentBranch),
                        mode: .twoDot
                    )
                }
                Button(lang.t("与当前工作区对比", "Compare with Working Tree"), systemImage: "rectangle.split.2x1") {
                    model.openCompare(
                        base: .commit(row.commit),
                        target: .workingTree(),
                        mode: .twoDot
                    )
                }
                Divider()
                Button(lang.t("设为对比基准 (Base)", "Pin as Compare Base"), systemImage: "pin") {
                    model.pinCompareBase(.commit(row.commit))
                }
                if let pinned = model.pinnedCompareBase, pinned.ref != row.commit.hash {
                    Button(lang.t("与基准「\(pinned.displayName)」对比", "Compare with \"\(pinned.displayName)\""), systemImage: "arrow.left.arrow.right") {
                        model.compareAgainstPinnedBase(.commit(row.commit), mode: .twoDot)
                    }
                }
            }
            Divider()
            Button(lang.t("从此提交创建分支...", "Create Branch from Commit..."), systemImage: "arrow.triangle.branch") {
                model.openCreateBranchSheet(from: .commit(row.commit.hash))
            }
            Button(lang.t("从此提交创建标签...", "Create Tag from Commit..."), systemImage: "tag") {
                model.tagTargetHash = row.commit.hash
                model.showCreateTagSheet = true
            }
            Button(lang.t("基于此提交新建工作树...", "New Worktree from Commit..."), systemImage: "plus.rectangle.on.rectangle") {
                model.worktreePresetBranch = nil
                model.worktreeStartPoint = row.commit.hash
                model.showCreateWorktreeSheet = true
            }
            Divider()
            Button(lang.t("检出此提交 (Detached HEAD)", "Checkout Commit (Detached HEAD)"), systemImage: "arrow.down.to.line") {
                Task { await model.checkoutBranch(row.commit.hash) }
            }
            Button(lang.t("Cherry-pick 到当前分支", "Cherry-pick to Current Branch"), systemImage: "arrowshape.turn.up.right") {
                Task { await model.cherryPick(row.commit.hash) }
            }
            Button(lang.t("Revert 此提交", "Revert Commit"), systemImage: "arrow.uturn.backward") {
                Task { await model.revertCommit(row.commit.hash) }
            }
            Divider()
            Button(lang.t("交互式变基到此提交之上…", "Interactive Rebase onto Here…"), systemImage: "arrow.triangle.swap") {
                model.openInteractiveRebase(
                    baseRef: row.commit.hash,
                    displayName: row.commit.shortHash
                )
            }
            GlassSubmenu(lang.t("重置当前分支到此提交 (Reset)", "Reset Current Branch to Commit"), icon: "arrow.uturn.backward") {
                Button(lang.t("Soft (保留暂存区和工作区)", "Soft (keep index and working tree)"), systemImage: "square.3.layers.3d") {
                    confirmReset(hash: row.commit.hash, mode: "--soft")
                }
                Button(lang.t("Mixed (保留工作区)", "Mixed (keep working tree)"), systemImage: "square.2.layers.3d") {
                    confirmReset(hash: row.commit.hash, mode: "--mixed")
                }
                Button(lang.t("Hard (丢弃所有未提交改动)", "Hard (discard all uncommitted changes)"), systemImage: "exclamationmark.triangle", role: .destructive) {
                    confirmReset(hash: row.commit.hash, mode: "--hard")
                }
            }
        }
    }

    private func confirmReset(hash: String, mode: String) {
        let hard = mode == "--hard"
        confirmDialog = GlassConfirmDialogData(
            title: lang.t("确认执行 Reset \(mode)？", "Confirm Reset \(mode)?"),
            subtitle: String(hash.prefix(12)),
            message: hard
                ? lang.t("Hard Reset 会丢弃工作区与暂存区中的所有未提交改动！", "Hard reset discards all uncommitted changes in the working tree and index!")
                : lang.t("将当前分支指针移动到目标提交。", "Move the current branch pointer to the target commit."),
            confirmTitle: lang.t("确认重置", "Confirm Reset"), isDestructive: hard
        ) {
            Task { await model.resetToCommit(hash, mode: mode) }
        }
    }

    private func refBadge(_ ref: GitRef) -> some View {
        let color: Color
        let icon: String
        switch ref.kind {
        case .head:
            color = Color(hex: 0x2563EB)
            icon = "location.fill"
        case .localBranch:
            color = Color(hex: 0x10B981)
            icon = "arrow.triangle.branch"
        case .remoteBranch:
            color = Color(hex: 0x8B5CF6)
            icon = "cloud"
        case .tag:
            color = Color(hex: 0xF59E0B)
            icon = "tag.fill"
        }
        return HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .bold))
            Text(ref.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(ref.kind == .head ? .white : color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(ref.kind == .head ? color : color.opacity(0.14), in: Capsule())
    }

    private func uncommittedTopRow(
        commitColWidth: CGFloat,
        authorColWidth: CGFloat,
        dateColWidth: CGFloat
    ) -> some View {
        let isSelected = model.isSelectingUncommittedInHistory
        let stagedCount = model.stagedFiles.count
        let unstagedCount = model.unstagedFiles.count

        return HStack(spacing: 0) {
            Canvas { context, size in
                let midY = size.height / 2
                let cx: CGFloat = 10
                var line = Path()
                line.move(to: CGPoint(x: cx, y: midY))
                line.addLine(to: CGPoint(x: cx, y: size.height))
                context.stroke(line, with: .color(Color(hex: 0xF06A4E).opacity(0.65)), style: StrokeStyle(lineWidth: 2, dash: [3, 2]))

                let r: CGFloat = 4.6
                let dotRect = CGRect(x: cx - r, y: midY - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: dotRect), with: .color(scheme == .dark ? Color(hex: 0x161A24) : .white))
                context.stroke(Path(ellipseIn: dotRect), with: .color(Color(hex: 0xF06A4E)), style: StrokeStyle(lineWidth: 1.8, dash: [2.5, 1.8]))
            }
            .frame(width: graphColumnWidth, height: rowHeight + 2)
            .padding(.leading, 12)

            HStack(spacing: 6) {
                StatusBadgePill(text: lang.t("工作区", "Workspace"), icon: "pencil.line", tint: Color(hex: 0xF06A4E), filled: true)
                Text(lang.t("未提交改动", "Uncommitted Changes"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                if model.changesViewMode == .changelists {
                    if model.modifiedChangesCount > 0 {
                        StatusBadgePill(
                            text: lang.t("更改 \(model.modifiedChangesCount)", "Modified \(model.modifiedChangesCount)"),
                            tint: GitXTheme.changeKindColor(.modified, scheme: scheme)
                        )
                    }
                    if model.addedChangesCount > 0 {
                        StatusBadgePill(
                            text: lang.t("新增 \(model.addedChangesCount)", "Added \(model.addedChangesCount)"),
                            tint: GitXTheme.changeKindColor(.untracked, scheme: scheme)
                        )
                    }
                    if model.deletedChangesCount > 0 {
                        StatusBadgePill(
                            text: lang.t("删除 \(model.deletedChangesCount)", "Deleted \(model.deletedChangesCount)"),
                            tint: GitXTheme.changeKindColor(.deleted, scheme: scheme)
                        )
                    }
                } else {
                    if stagedCount > 0 {
                        StatusBadgePill(text: lang.t("已暂存 \(stagedCount)", "Staged \(stagedCount)"), tint: Color(hex: 0x10B981))
                    }
                    if unstagedCount > 0 {
                        StatusBadgePill(text: lang.t("未暂存 \(unstagedCount)", "Unstaged \(unstagedCount)"), tint: Color(hex: 0xF59E0B))
                    }
                }
                Spacer(minLength: 8)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Text("WIP")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(hex: 0xF06A4E))
                .frame(width: commitColWidth, alignment: .leading)

            Text(SSHGitRoute.matches(model.repository.path) ? "SSH" : lang.t("当前本地", "Local"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: authorColWidth, alignment: .leading)

            Text(lang.t("实时", "Live"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(hex: 0xF06A4E))
                .lineLimit(1)
                .frame(width: dateColWidth, alignment: .trailing)
                .padding(.trailing, 14)
        }
        .frame(height: rowHeight + 2)
        .background(isSelected ? Color(hex: 0xF06A4E).opacity(scheme == .dark ? 0.20 : 0.12) : Color(hex: 0xF06A4E).opacity(scheme == .dark ? 0.08 : 0.04))
        .contentShape(Rectangle())
        .onTapGesture {
            let isDoubleClick = (NSApp.currentEvent?.clickCount ?? 1) >= 2
            model.selectUncommittedInHistory()
            if isDoubleClick && model.historyLayout.focus == .firstOnly {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    model.historyLayout.focus = .both
                }
            }
        }
    }

    private func emptyDetailPane(_ placeholder: HistoryDetailPlaceholder) -> some View {
        VStack(spacing: 12) {
            switch placeholder {
            case .loading:
                ProgressView(lang.t("正在加载提交历史...", "Loading commit history..."))
            case .noResults:
                Text(lang.t("当前列表没有提交记录", "No commits in the current list"))
            case .noSelection:
                Text(lang.t("请在提交图中选择一条提交", "Select a commit in the graph"))
            }
            if model.historyLayout.focus == .secondOnly {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        model.historyLayout.focus = .both
                    }
                } label: {
                    Label(lang.t("返回分栏", "Show Split View"), systemImage: "rectangle.split.1x2")
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .medium))
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(cornerRadius: 16, padding: 12)
    }

    private var commitDetailPane: some View {
        GlassSplitView(
            axis: .horizontal,
            sizing: .fixedFirst(defaultSize: 320, maxFirst: HistoryPaneLayout.maxFileListWidth),
            minFirst: WorkspaceLayoutMetrics.historyDetailLeftMinWidth,
            minSecond: WorkspaceLayoutMetrics.historyDetailRightMinWidth,
            spacing: 12,
            preferredSize: $model.historyLayout.fileListWidth,
            accentColor: GitXTheme.editor.accent
        ) {
            // Left: Inline Uncommitted, Inline Two-Commit Compare, OR Commit Metadata + Changed Files
            VStack(alignment: .leading, spacing: 10) {
                if model.isSelectingUncommittedInHistory {
                    inlineUncommittedPane
                } else if model.isComparingTwoCommits,
                          let baseCommit = model.comparedCommitBase,
                          let targetCommit = model.comparedCommitTarget {
                    inlineTwoCommitComparePane(base: baseCommit, target: targetCommit)
                } else if let commit = model.selectedCommit {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(commit.subject)
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(2)
                        HStack(spacing: 8) {
                            Text(commit.shortHash)
                                .font(.system(size: 10.5, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
                            Text(commit.authorName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(DateDisplay.compactDateTimeString(from: commit.authorDate, language: lang))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        if !commit.body.isEmpty {
                            Text(commit.body)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                                .padding(.top, 2)
                        }
                    }

                    Divider()

                    HStack(spacing: 6) {
                        GlassPillSegmentedControl(
                            options: CommitDetailFilesTab.allCases,
                            selection: Binding(
                                get: { model.commitDetailFilesTab },
                                set: { model.setCommitDetailFilesTab($0) }
                            ),
                            label: { tab in
                                tab == .changedFiles
                                    ? lang.t("本次变更 (\(model.selectedCommitFiles.count))", "Changed (\(model.selectedCommitFiles.count))")
                                    : lang.t("完整文件树", "File Tree")
                            },
                            fullWidth: true,
                            size: .compact
                        )
                    }

                    if model.commitDetailFilesTab == .changedFiles {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(model.selectedCommitFiles) { file in
                                    let isSelected = model.selectedCommitFilePath == file.path
                                    HStack(spacing: 6) {
                                        Text(file.status)
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(file.status == "A" ? Color(hex: 0x10B981) : (file.status == "D" ? Color(hex: 0xEF4444) : Color(hex: 0xF59E0B)))
                                            .frame(width: 14)
                                        Text(file.path)
                                            .font(.system(size: 11.5))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        if file.additions > 0 {
                                            Text("+\(file.additions)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(Color(hex: 0x10B981))
                                        }
                                        if file.deletions > 0 {
                                            Text("-\(file.deletions)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(Color(hex: 0xEF4444))
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(isSelected ? GitXTheme.editor.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.selectCommitFile(file.path)
                                    }
                                    .glassActions {
                                        let targetPathForHistory = file.status == "D" ? (file.oldPath ?? file.path) : file.path
                                        Button(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath") {
                                            model.openFileHistory(path: targetPathForHistory, revision: commit.hash)
                                        }
                                        if file.status != "D" {
                                            Button(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft") {
                                                model.openFileBlame(path: file.path, revision: commit.hash)
                                            }
                                            Button(lang.t("在完整文件树中查看", "Reveal in File Tree"), systemImage: "list.bullet.indent") {
                                                model.revealFileInCommitTree(file.path)
                                            }
                                            Divider()
                                            Button(lang.t("导出此版本...", "Export This Version..."), systemImage: "square.and.arrow.up") {
                                                Task { await model.exportHistoricalFile(revision: commit.hash, filePath: file.path) }
                                            }
                                            Button(lang.t("恢复到此版本...", "Restore to This Version..."), systemImage: "arrow.counterclockwise") {
                                                requestRestoreHistoricalFile(commit: commit, filePath: file.path)
                                            }
                                        }
                                        Divider()
                                        Button(!SSHGitRoute.matches(model.repository.path) ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程文件","Open Remote File"), systemImage: "folder") {
                                            model.revealRelativePathInFinder(file.path)
                                        }
                                        Button(lang.t("复制相对路径", "Copy Relative Path"), systemImage: "link") {
                                            model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        commitFileTreePane(for: commit)
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 12)
        } second: {
            // Right: Conflict Resolver or Diff
            if model.isSelectingUncommittedInHistory, let file = model.selectedFile {
                if file.isConflicted {
                    ConflictResolverView(model: model, file: file)
                } else {
                    DiffView(
                        files: model.activeDiffFiles,
                        isLoading: model.isLoadingDiff,
                        headerTitle: file.path,
                        mode: model.changesViewMode == .changelists ? .readOnly : (model.selectedFileIsStaged ? .staged : (file.isUntracked ? .readOnly : .unstaged)),
                        onStageHunk: { diffFile, hunk in
                            Task { await model.stageHunk(file: diffFile, hunk: hunk) }
                        },
                        onUnstageHunk: { diffFile, hunk in
                            Task { await model.unstageHunk(file: diffFile, hunk: hunk) }
                        },
                        onDiscardHunk: { diffFile, hunk in
                            Task { await model.discardHunk(file: diffFile, hunk: hunk) }
                        },
                        onStageLines: { diffFile, lineIDs in
                            Task { await model.stageLines(file: diffFile, lineIDs: lineIDs) }
                        },
                        onUnstageLines: { diffFile, lineIDs in
                            Task { await model.unstageLines(file: diffFile, lineIDs: lineIDs) }
                        },
                        onDiscardLines: { diffFile, lineIDs in
                            confirmDialog = GlassConfirmDialogData(
                                title: lang.t("确认回滚选中的 \(lineIDs.count) 行变更？", "Discard \(lineIDs.count) selected line(s)?"),
                                subtitle: diffFile.newPath,
                                message: lang.t("该操作将直接丢弃工作区中选中的修改行，且无法通过 Git 撤销。", "This will permanently discard the selected line changes from your working tree."),
                                confirmTitle: lang.t("确认回滚", "Discard Lines"),
                                symbol: "arrow.uturn.backward",
                                accentIndex: 0,
                                isDestructive: true
                            ) {
                                Task { await model.discardLines(file: diffFile, lineIDs: lineIDs) }
                            }
                        },
                        onShowFileHistory: file.isUntracked ? nil : {
                            model.openFileHistory(path: file.path)
                        },
                        onShowBlame: file.isUntracked ? nil : {
                            model.openFileBlame(path: file.path)
                        },
                        imageSource: ImageDiffSource.forWorkingChange(
                            repoPath: model.repository.path,
                            file: file,
                            staged: model.changesViewMode == .changelists ? false : model.selectedFileIsStaged
                        )
                    )
                }
            } else if model.isComparingTwoCommits,
                      let baseCommit = model.comparedCommitBase,
                      let targetCommit = model.comparedCommitTarget {
                DiffView(
                    files: model.inlineCompareDiffFiles,
                    isLoading: model.isLoadingInlineCompareDiff,
                    headerTitle: model.inlineCompareSelectedFile.map { "\(baseCommit.shortHash) → \(targetCommit.shortHash) · \($0.path)" },
                    mode: .readOnly,
                    onShowFileHistory: model.inlineCompareSelectedFile.map { stat in
                        { model.openFileHistory(path: stat.path, revision: targetCommit.hash) }
                    },
                    onShowBlame: model.inlineCompareSelectedFile.flatMap { stat -> (() -> Void)? in
                        guard stat.status != "D" else { return nil }
                        return { model.openFileBlame(path: stat.path, revision: targetCommit.hash) }
                    },
                    imageSource: model.inlineCompareSelectedFile.flatMap { stat -> ImageDiffSource? in
                        guard ImageDiffService.isSupportedImagePath(stat.path)
                            || (stat.oldPath.map(ImageDiffService.isSupportedImagePath) ?? false) else {
                            return nil
                        }
                        let st = stat.status.prefix(1)
                        return ImageDiffSource(
                            repoPath: model.repository.path,
                            oldPath: stat.oldPath,
                            newPath: stat.path,
                            oldRef: st == "A" ? nil : .revision(baseCommit.hash),
                            newRef: st == "D" ? nil : .revision(targetCommit.hash)
                        )
                    }
                )
            } else if let commit = model.selectedCommit, model.commitDetailFilesTab == .fullTree {
                historicalTreePreviewPane(for: commit)
            } else {
                let activeStat = model.selectedCommitFiles.first { $0.path == model.selectedCommitFilePath }
                DiffView(
                    files: model.selectedCommitDiffFiles,
                    headerTitle: model.selectedCommitFilePath,
                    mode: .readOnly,
                    onShowFileHistory: (model.selectedCommit != nil && model.selectedCommitFilePath != nil) ? {
                        guard let commit = model.selectedCommit, let path = model.selectedCommitFilePath else { return }
                        let target = activeStat?.status == "D" ? (activeStat?.oldPath ?? path) : path
                        model.openFileHistory(path: target, revision: commit.hash)
                    } : nil,
                    onShowBlame: (model.selectedCommit != nil && model.selectedCommitFilePath != nil && activeStat?.status != "D") ? {
                        guard let commit = model.selectedCommit, let path = model.selectedCommitFilePath else { return }
                        model.openFileBlame(path: path, revision: commit.hash)
                    } : nil,
                    imageSource: (model.selectedCommit != nil && model.selectedCommitFilePath != nil)
                        ? ImageDiffSource.forCommitFile(
                            repoPath: model.repository.path,
                            commitHash: model.selectedCommit!.hash,
                            filePath: model.selectedCommitFilePath!,
                            oldPath: activeStat?.oldPath,
                            status: activeStat?.status
                        )
                        : nil
                )
            }
        }
    }

    private var inlineUncommittedPane: some View {
        let isChangeListMode = model.changesViewMode == .changelists
        let repoAccent = GitXTheme.editor.accent

        return VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    Text(lang.t("未提交改动 (\(model.changes.count))", "Uncommitted Changes (\(model.changes.count))"))
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            model.setUseTreeView(!model.useTreeView)
                        }
                    } label: {
                        Image(systemName: model.useTreeView ? "list.bullet" : "folder.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(model.useTreeView ? repoAccent : .secondary)
                            .frame(width: 22, height: 22)
                            .background(
                                model.useTreeView
                                    ? repoAccent.opacity(scheme == .dark ? 0.22 : 0.13)
                                    : GitXTheme.subtleFill(scheme: scheme),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .help(model.useTreeView ? lang.t("切换为平铺列表", "Switch to Flat List") : lang.t("切换为目录树视图", "Switch to Tree View"))

                    if isChangeListMode {
                        Button {
                            model.moveAfterCreatePaths = []
                            model.showCreateChangeListSheet = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(repoAccent)
                                .frame(width: 22, height: 22)
                                .background(repoAccent.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(lang.t("新建变更列表", "New Changelist"))
                    } else if !model.unstagedFiles.isEmpty {
                        Button(lang.t("全部暂存", "Stage All")) {
                            Task { await model.stageAll() }
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF06A4E))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(hex: 0xF06A4E).opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                    }

                    Button(lang.t("完整视图", "Full View")) {
                        model.selectedTab = .changes
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x3B82F6))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(hex: 0x3B82F6).opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                }

                GlassPillSegmentedControl(
                    options: ChangesViewMode.allCases,
                    selection: Binding(
                        get: { model.changesViewMode },
                        set: { newMode in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                model.setChangesViewMode(newMode)
                            }
                        }
                    ),
                    label: { $0.title(in: lang) },
                    icon: { $0.icon },
                    fullWidth: true,
                    size: .compact
                )
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: isChangeListMode ? 6 : 2) {
                    if isChangeListMode {
                        ForEach(model.changeListSections) { section in
                            inlineChangeListSection(section)
                        }
                        if !model.allUnversionedFiles.isEmpty || hoveredInlineDropUnversioned {
                            inlineUnversionedSection
                        }
                    } else if model.useTreeView {
                        if !model.stagedFiles.isEmpty {
                            Text(lang.t("已暂存 (\(model.stagedFiles.count))", "Staged (\(model.stagedFiles.count))"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x10B981))
                                .padding(.horizontal, 6)
                                .padding(.top, 2)
                            ForEach(model.allStagedTreeRows) { row in
                                if row.isDirectory {
                                    inlineTreeDirectoryRow(
                                        row,
                                        accent: Color(hex: 0x10B981),
                                        isProtected: false,
                                        showCheckbox: false,
                                        otherLists: []
                                    )
                                } else if let file = row.change {
                                    inlineChangeRow(file, staged: true, indent: CGFloat(row.depth * 13), showDirectory: false)
                                }
                            }
                        }
                        if !model.unstagedFiles.isEmpty {
                            Text(lang.t("未暂存 (\(model.unstagedFiles.count))", "Unstaged (\(model.unstagedFiles.count))"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xF06A4E))
                                .padding(.horizontal, 6)
                                .padding(.top, model.stagedFiles.isEmpty ? 2 : 6)
                            ForEach(model.allUnstagedTreeRows) { row in
                                if row.isDirectory {
                                    inlineTreeDirectoryRow(
                                        row,
                                        accent: Color(hex: 0xF06A4E),
                                        isProtected: false,
                                        showCheckbox: false,
                                        otherLists: []
                                    )
                                } else if let file = row.change {
                                    inlineChangeRow(file, staged: false, indent: CGFloat(row.depth * 13), showDirectory: false)
                                }
                            }
                        }
                    } else {
                        ForEach(model.stagedFiles) { file in
                            inlineChangeRow(file, staged: true)
                        }
                        ForEach(model.unstagedFiles) { file in
                            inlineChangeRow(file, staged: false)
                        }
                    }
                }
            }

            Divider()

            // Quick single-line commit bar right inside History
            HStack(spacing: 7) {
                let placeholder = isChangeListMode
                    ? lang.t(
                        "快捷提交摘要（已选 \(model.selectedFilesForChangeListCommit.count) 个文件）...",
                        "Quick commit summary (\(model.selectedFilesForChangeListCommit.count) selected)..."
                    )
                    : lang.t("快捷提交摘要...", "Quick commit summary...")
                TextField(placeholder, text: $model.commitSummary)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .glassFieldSurface(cornerRadius: 8)
                    .onSubmit {
                        if model.canCommit {
                            Task { await model.submitCommit() }
                        }
                    }

                Button(lang.t("提交", "Commit")) {
                    Task { await model.submitCommit() }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .compact))
                .disabled(!model.canCommit)
            }
        }
    }

    private func inlineChangeListSection(_ section: ChangeListSection) -> some View {
        let list = section.list
        let accent = GitXTheme.accentColor(for: list.accentIndex)
        let isDropTargeted = hoveredInlineDropListId == list.id
        let checkState = model.checkState(for: section)
        let displayName = list.displayName(in: lang)
        let checkSymbol: String = {
            switch checkState {
            case .all: return "checkmark.square.fill"
            case .partial: return "minus.square.fill"
            case .none: return "square"
            }
        }()

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.toggleChangeListCollapsed(id: list.id)
                    }
                } label: {
                    Image(systemName: list.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if list.isExcludedFromCommit {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF29F3D))
                        .frame(width: 13, height: 13)
                } else {
                    Button {
                        model.toggleChangeListCommitSelection(section)
                    } label: {
                        Image(systemName: checkSymbol)
                            .font(.system(size: 12))
                            .foregroundStyle(checkState == .none ? .secondary : accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(section.allActiveFiles.isEmpty)
                }

                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)

                Text(displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)

                Text(lang.t("\(section.allActiveFiles.count) 个文件", "\(section.allActiveFiles.count) file(s)"))
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 0.5)
                    .background(accent.opacity(0.13), in: Capsule())

                if list.isActive {
                    Text(lang.t("激活", "Active"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 0.5)
                        .background(accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())
                }

                if list.isExcludedFromCommit {
                    Text(lang.t("不提交", "Protected"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF29F3D))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 0.5)
                        .background(Color(hex: 0xF29F3D).opacity(scheme == .dark ? 0.20 : 0.12), in: Capsule())
                }

                Spacer(minLength: 4)

                GlassDropdown {
                    if !list.isActive {
                        Button {
                            model.setActiveChangeList(id: list.id)
                        } label: {
                            Label(lang.t("设为激活列表", "Set as Active"), systemImage: "bolt.circle")
                        }
                    }

                    Button {
                        Task { await model.stashChangeList(section) }
                    } label: {
                        Label(lang.t("贮藏此列表", "Stash Changelist"), systemImage: "archivebox")
                    }
                    .disabled(section.allActiveFiles.isEmpty)

                    Button {
                        model.toggleChangeListProtection(id: list.id)
                    } label: {
                        Label(
                            list.isExcludedFromCommit
                                ? lang.t("关闭不提交保护", "Disable Commit Protection")
                                : lang.t("开启不提交保护", "Protect from Commit"),
                            systemImage: list.isExcludedFromCommit ? "lock.open" : "lock"
                        )
                    }

                    Button {
                        model.editingChangeList = list
                    } label: {
                        Label(lang.t("编辑列表...", "Edit List..."), systemImage: "pencil")
                    }

                    if !list.isDefault {
                        Divider()
                        Button(role: .destructive) {
                            model.deleteChangeList(id: list.id)
                        } label: {
                            Label(lang.t("删除变更列表", "Delete Changelist"), systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: Circle())
                        .contentShape(Circle())
                }
                .fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)

            if !list.isCollapsed {
                if section.allActiveFiles.isEmpty {
                    let emptyText: String = {
                        if list.isExcludedFromCommit && section.rememberedCleanCount > 0 {
                            return lang.t(
                                "当前无改动，已记住 \(section.rememberedCleanCount) 个保护路径",
                                "No changes · \(section.rememberedCleanCount) protected path(s) remembered"
                            )
                        }
                        return lang.t("拖入文件归类到此列表", "Drag files here")
                    }()
                    Text(emptyText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 24)
                        .padding(.vertical, 3)
                } else if model.useTreeView {
                    ForEach(section.allTreeRows) { row in
                        if row.isDirectory {
                            inlineTreeDirectoryRow(
                                row,
                                accent: accent,
                                isProtected: list.isExcludedFromCommit,
                                showCheckbox: true,
                                otherLists: model.changeListState.lists.filter { $0.id != list.id }
                            )
                        } else if let file = row.change {
                            inlineChangeListFileRow(
                                file,
                                in: list,
                                accent: accent,
                                indent: CGFloat(row.depth * 13),
                                showDirectory: false
                            )
                        }
                    }
                } else {
                    ForEach(section.allActiveFiles) { file in
                        inlineChangeListFileRow(file, in: list, accent: accent)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isDropTargeted ? accent.opacity(scheme == .dark ? 0.14 : 0.08) : GitXTheme.subtleFill(scheme: scheme).opacity(0.5))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isDropTargeted ? accent : GitXTheme.cardBorder(scheme: scheme).opacity(0.7), lineWidth: isDropTargeted ? 1.5 : 0.75)
                .allowsHitTesting(false)
        }
        .dropDestination(for: String.self) { droppedPaths, _ in
            guard !droppedPaths.isEmpty else { return false }
            model.moveFiles(droppedPaths, to: list.id)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.14)) {
                if targeted {
                    hoveredInlineDropListId = list.id
                } else if hoveredInlineDropListId == list.id {
                    hoveredInlineDropListId = nil
                }
            }
        }
    }

    private func inlineChangeListFileRow(
        _ file: GitFileChange,
        in list: ChangeList,
        accent: Color,
        indent: CGFloat = 0,
        showDirectory: Bool = true
    ) -> some View {
        let isSelected = model.selectedFile?.path == file.path
        let isChecked = !list.isExcludedFromCommit && model.selectedCommitPaths.contains(file.path)
        let otherLists = model.changeListState.lists.filter { $0.id != list.id }
        let kind: GitChangeKind = {
            if file.isConflicted { return .unmerged }
            if file.isUntracked { return .untracked }
            return file.indexKind ?? file.workTreeKind ?? .modified
        }()
        let kindColor = GitXTheme.changeKindColor(kind, scheme: scheme)

        return HStack(spacing: 6) {
            if list.isExcludedFromCommit {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color(hex: 0xF29F3D).opacity(0.85))
                    .frame(width: 12, height: 12)
            } else {
                Button {
                    model.toggleFileCommitSelection(file.path, in: list)
                } label: {
                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12))
                        .foregroundStyle(isChecked ? accent : .secondary)
                }
                .buttonStyle(.plain)
            }

            Text(kind.label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 15.5, height: 15.5)
                .background(kindColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            HStack(spacing: 5) {
                Text(file.fileName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(GitXTheme.changeFileNameColor(kind, scheme: scheme, isProtected: list.isExcludedFromCommit))
                    .strikethrough(kind == .deleted)
                    .lineLimit(1)
                    .layoutPriority(1)
                if showDirectory && !file.directoryPath.isEmpty {
                    Text(file.directoryPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 2)
        }
        .padding(.leading, 16 + indent)
        .padding(.trailing, 6)
        .padding(.vertical, 3.5)
        .background(isSelected ? GitXTheme.editor.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectFile(file, staged: false)
        }
        .draggable(file.path)
        .glassActions {
            if !list.isExcludedFromCommit {
                Button(isChecked ? lang.t("取消勾选提交", "Exclude from Commit") : lang.t("勾选加入提交", "Include in Commit")) {
                    model.toggleFileCommitSelection(file.path, in: list)
                }
            }
            GlassSubmenu(lang.t("移动到变更列表", "Move to Changelist"), icon: "folder") {
                ForEach(otherLists) { target in
                    Button {
                        model.moveFiles([file.path], to: target.id)
                    } label: {
                        Label(
                            target.displayName(in: lang),
                            systemImage: target.isExcludedFromCommit ? "lock.fill" : "list.bullet.rectangle.portrait"
                        )
                    }
                }
                if file.isUntracked {
                    Divider()
                    Button {
                        model.moveFilesToUnversioned([file.path])
                    } label: {
                        Label(lang.t("移回新增 / 未跟踪", "Move Back to New / Unversioned"), systemImage: "arrow.uturn.down.circle")
                    }
                }
                if !otherLists.isEmpty {
                    Divider()
                }
                Button {
                    model.moveAfterCreatePaths = [file.path]
                    model.showCreateChangeListSheet = true
                } label: {
                    Label(lang.t("新建变更列表并移动...", "New Changelist and Move..."), systemImage: "plus")
                }
            }
            if !file.isUntracked {
                Divider()
                Button {
                    model.openFileHistory(path: file.path)
                } label: {
                    Label(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath")
                }
                Button {
                    model.openFileBlame(path: file.path)
                } label: {
                    Label(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft")
                }
            }
        }
    }

    private var inlineUnversionedSection: some View {
        let accent = GitXTheme.changeKindColor(.untracked, scheme: scheme)
        let checkState = model.unversionedCheckState()
        let checkSymbol: String = {
            switch checkState {
            case .all: return "checkmark.square.fill"
            case .partial: return "minus.square.fill"
            case .none: return "square"
            }
        }()

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.isUnversionedCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: model.isUnversionedCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    model.toggleUnversionedSelection()
                } label: {
                    Image(systemName: checkSymbol)
                        .font(.system(size: 12))
                        .foregroundStyle(checkState == .none ? .secondary : accent)
                }
                .buttonStyle(.plain)
                .disabled(model.allUnversionedFiles.isEmpty)

                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)

                Text(lang.t("新增 / 未跟踪", "New / Unversioned"))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)

                Text(lang.t("\(model.allUnversionedFiles.count) 个文件", "\(model.allUnversionedFiles.count) file(s)"))
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 0.5)
                    .background(accent.opacity(0.13), in: Capsule())

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)

            if !model.isUnversionedCollapsed {
                if model.allUnversionedFiles.isEmpty {
                    Text(lang.t("拖入未跟踪文件", "Drop untracked files here"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 24)
                        .padding(.vertical, 3)
                } else if model.useTreeView {
                    ForEach(model.allUnversionedTreeRows) { row in
                        if row.isDirectory {
                            inlineTreeDirectoryRow(
                                row,
                                accent: accent,
                                isProtected: false,
                                showCheckbox: true,
                                otherLists: model.changeListState.lists.filter { !$0.isDefault }
                            )
                        } else if let file = row.change {
                            inlineUnversionedFileRow(
                                file,
                                accent: accent,
                                indent: CGFloat(row.depth * 13),
                                showDirectory: false
                            )
                        }
                    }
                } else {
                    ForEach(model.allUnversionedFiles) { file in
                        inlineUnversionedFileRow(file, accent: accent)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hoveredInlineDropUnversioned ? accent.opacity(scheme == .dark ? 0.14 : 0.08) : GitXTheme.subtleFill(scheme: scheme).opacity(0.5))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(hoveredInlineDropUnversioned ? accent : GitXTheme.cardBorder(scheme: scheme).opacity(0.7), lineWidth: hoveredInlineDropUnversioned ? 1.5 : 0.75)
                .allowsHitTesting(false)
        }
        .dropDestination(for: String.self) { droppedPaths, _ in
            let untrackedSet = Set(model.changes.filter(\.isUntracked).map(\.path))
            let validPaths = droppedPaths.filter { untrackedSet.contains($0) }
            guard !validPaths.isEmpty else { return false }
            model.moveFilesToUnversioned(validPaths)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredInlineDropUnversioned = targeted
            }
        }
    }

    private func inlineTreeDirectoryRow(
        _ row: FlatFileTreeRow,
        accent: Color,
        isProtected: Bool,
        showCheckbox: Bool,
        otherLists: [ChangeList]
    ) -> some View {
        let dirCheckState = model.checkState(forFilePaths: row.descendantFilePaths, isProtected: isProtected)
        let dirCheckSymbol: String = {
            switch dirCheckState {
            case .all: return "checkmark.square.fill"
            case .partial: return "minus.square.fill"
            case .none: return "square"
            }
        }()

        return HStack(spacing: 5) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    model.toggleTreeDirectoryCollapsed(row.collapseKey)
                }
            } label: {
                Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 11, height: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showCheckbox {
                if isProtected {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: 0xF29F3D).opacity(0.85))
                        .frame(width: 12, height: 12)
                } else {
                    Button {
                        model.toggleFilesCommitSelection(row.descendantFilePaths, isProtected: isProtected)
                    } label: {
                        Image(systemName: dirCheckSymbol)
                            .font(.system(size: 12))
                            .foregroundStyle(dirCheckState == .none ? .secondary : accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            Image(systemName: "folder.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(accent.opacity(0.85))

            Text(row.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isProtected ? .secondary : .primary)
                .lineLimit(1)

            Text("\(row.descendantFilePaths.count)")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 2)
        }
        .padding(.leading, CGFloat(row.depth * 13 + 12))
        .padding(.trailing, 6)
        .padding(.vertical, 2.5)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.14)) {
                model.toggleTreeDirectoryCollapsed(row.collapseKey)
            }
        }
        .glassActions {
            if showCheckbox && !isProtected {
                Button(dirCheckState == .all ? lang.t("取消勾选此目录", "Uncheck Directory") : lang.t("勾选此目录下全部文件", "Check Directory")) {
                    model.toggleFilesCommitSelection(row.descendantFilePaths, isProtected: isProtected)
                }
            }
            if model.changesViewMode == .changelists {
                GlassSubmenu(lang.t("将此目录 \(row.descendantFilePaths.count) 个文件移动到", "Move \(row.descendantFilePaths.count) File(s) to"), icon: "folder") {
                    ForEach(otherLists) { target in
                        Button {
                            model.moveFiles(row.descendantFilePaths, to: target.id)
                        } label: {
                            Label(
                                target.displayName(in: lang),
                                systemImage: target.isExcludedFromCommit ? "lock.fill" : "list.bullet.rectangle.portrait"
                            )
                        }
                    }
                    if !otherLists.isEmpty {
                        Divider()
                    }
                    Button {
                        model.moveAfterCreatePaths = row.descendantFilePaths
                        model.showCreateChangeListSheet = true
                    } label: {
                        Label(lang.t("新建变更列表并移动...", "New Changelist and Move..."), systemImage: "plus")
                    }
                }
            }
        }
    }

    private func inlineUnversionedFileRow(
        _ file: GitFileChange,
        accent: Color,
        indent: CGFloat = 0,
        showDirectory: Bool = true
    ) -> some View {
        let isSelected = model.selectedFile?.path == file.path
        let isChecked = model.selectedCommitPaths.contains(file.path)

        return HStack(spacing: 6) {
            Button {
                model.toggleUnversionedFileSelection(file.path)
            } label: {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(isChecked ? accent : .secondary)
            }
            .buttonStyle(.plain)

            Text(GitChangeKind.untracked.label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 15.5, height: 15.5)
                .background(accent, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            HStack(spacing: 5) {
                Text(file.fileName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(GitXTheme.changeFileNameColor(.untracked, scheme: scheme))
                    .lineLimit(1)
                    .layoutPriority(1)
                if showDirectory && !file.directoryPath.isEmpty {
                    Text(file.directoryPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 2)
        }
        .padding(.leading, 16 + indent)
        .padding(.trailing, 6)
        .padding(.vertical, 3.5)
        .background(isSelected ? GitXTheme.editor.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectFile(file, staged: false)
        }
        .draggable(file.path)
        .glassActions {
            Button(isChecked ? lang.t("取消勾选提交", "Exclude from Commit") : lang.t("勾选加入提交", "Include in Commit")) {
                model.toggleUnversionedFileSelection(file.path)
            }
            Button {
                Task { await model.stageFile(file) }
            } label: {
                Label(lang.t("加入版本控制并移入「更改」", "Add to Version Control (Move to Changes)"), systemImage: "plus.circle")
            }
            GlassSubmenu(lang.t("移动到变更列表", "Move to Changelist"), icon: "folder") {
                ForEach(model.changeListState.lists.filter { !$0.isDefault }) { target in
                    Button {
                        model.moveFiles([file.path], to: target.id)
                    } label: {
                        Label(
                            target.displayName(in: lang),
                            systemImage: target.isExcludedFromCommit ? "lock.fill" : "list.bullet.rectangle.portrait"
                        )
                    }
                }
                if model.changeListState.lists.contains(where: { !$0.isDefault }) {
                    Divider()
                }
                Button {
                    model.moveAfterCreatePaths = [file.path]
                    model.showCreateChangeListSheet = true
                } label: {
                    Label(lang.t("新建变更列表并移动...", "New Changelist and Move..."), systemImage: "plus")
                }
            }
            if !file.isUntracked {
                Divider()
                Button {
                    model.openFileHistory(path: file.path)
                } label: {
                    Label(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath")
                }
                Button {
                    model.openFileBlame(path: file.path)
                } label: {
                    Label(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft")
                }
            }
        }
    }

    private func inlineChangeRow(
        _ file: GitFileChange,
        staged: Bool,
        indent: CGFloat = 0,
        showDirectory: Bool = true
    ) -> some View {
        let isSelected = model.selectedFile?.path == file.path && model.selectedFileIsStaged == staged
        let kind = file.displayKind(forStaged: staged)
        let kindColor = GitXTheme.changeKindColor(kind, scheme: scheme)

        return HStack(spacing: 6) {
            Button {
                Task {
                    if staged { await model.unstageFile(file) } else { await model.stageFile(file) }
                }
            } label: {
                Image(systemName: staged ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(staged ? Color(hex: 0x10B981) : .secondary)
            }
            .buttonStyle(.plain)

            Text(kind.label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 15.5, height: 15.5)
                .background(kindColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            HStack(spacing: 5) {
                Text(file.fileName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(GitXTheme.changeFileNameColor(kind, scheme: scheme))
                    .strikethrough(kind == .deleted)
                    .lineLimit(1)
                    .layoutPriority(1)
                if showDirectory && !file.directoryPath.isEmpty {
                    Text(file.directoryPath)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 2)
            if staged {
                StatusBadgePill(text: lang.t("已暂存", "Staged"), tint: Color(hex: 0x10B981))
            }
        }
        .padding(.leading, 6 + indent)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(isSelected ? Color(hex: 0xF06A4E).opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectFile(file, staged: staged)
        }
        .glassActions {
            if !file.isUntracked {
                Button {
                    model.openFileHistory(path: file.path)
                } label: {
                    Label(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath")
                }
                Button {
                    model.openFileBlame(path: file.path)
                } label: {
                    Label(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft")
                }
                Divider()
            }
            Button {
                model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
            } label: {
                Label(lang.t("复制相对路径", "Copy Relative Path"), systemImage: "link")
            }
        }
    }

    private func commitFileTreePane(for commit: GitCommit) -> some View {
        let accent = GitXTheme.editor.accent
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    TextField(lang.t("搜索仓库文件...", "Filter repo files..."), text: $model.commitTreeFilterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !model.commitTreeFilterText.isEmpty {
                        Button {
                            model.commitTreeFilterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .glassFieldSurface(cornerRadius: 8)

                GlassCircleIconButton(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    size: 24,
                    iconSize: 9.5,
                    help: lang.t("展开全部目录", "Expand All")
                ) {
                    model.expandAllCommitTreeDirs()
                }

                GlassCircleIconButton(
                    symbol: "arrow.down.right.and.arrow.up.left",
                    size: 24,
                    iconSize: 9.5,
                    help: lang.t("折叠全部目录", "Collapse All")
                ) {
                    model.collapseAllCommitTreeDirs()
                }
            }

            if model.isLoadingCommitTree {
                ProgressView(lang.t("正在加载完整文件树...", "Loading repository tree..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.commitTreeRows.isEmpty {
                Text(lang.t("没有匹配的文件", "No matching files"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(lang.t("共 \(model.commitTreeEntries.count) 个文件 · \(commit.shortHash)", "\(model.commitTreeEntries.count) file(s) · \(commit.shortHash)"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 2)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1.5) {
                        ForEach(model.commitTreeRows) { row in
                            if row.isDirectory {
                                HStack(spacing: 5) {
                                    Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 10)
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(accent.opacity(0.8))
                                    Text(row.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    Text("\(row.fileCount)")
                                        .font(.system(size: 9.5, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                    Spacer(minLength: 2)
                                }
                                .padding(.leading, CGFloat(row.depth * 13 + 4))
                                .padding(.trailing, 6)
                                .padding(.vertical, 3.5)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(.easeOut(duration: 0.12)) {
                                        model.toggleCommitTreeDirectory(row.fullPath)
                                    }
                                }
                            } else if let entry = row.entry {
                                let isSelected = model.selectedTreeFileEntry?.path == entry.path
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(isSelected ? accent : .secondary)
                                        .frame(width: 12)
                                    Text(row.name)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    if !entry.formattedSize.isEmpty {
                                        Text(entry.formattedSize)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.leading, CGFloat(row.depth * 13 + 16))
                                .padding(.trailing, 6)
                                .padding(.vertical, 3.5)
                                .background(
                                    isSelected ? accent.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.selectCommitTreeEntry(entry)
                                }
                                .glassActions {
                                    Button(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath") {
                                        model.openFileHistory(path: entry.path, revision: commit.hash)
                                    }
                                    Button(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft") {
                                        model.openFileBlame(path: entry.path, revision: commit.hash)
                                    }
                                    Divider()
                                    Button(lang.t("导出到本地...", "Export..."), systemImage: "square.and.arrow.up") {
                                        Task { await model.exportHistoricalFile(revision: commit.hash, filePath: entry.path) }
                                    }
                                    Button(lang.t("恢复到此版本...", "Restore to This Version..."), systemImage: "arrow.counterclockwise") {
                                        requestRestoreHistoricalFile(commit: commit, filePath: entry.path)
                                    }
                                    Divider()
                                    Button(lang.t("复制相对路径", "Copy Relative Path"), systemImage: "link") {
                                        model.copyToClipboard(entry.path, label: lang.t("已复制路径", "Copied path"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func historicalTreePreviewPane(for commit: GitCommit) -> some View {
        let accent = GitXTheme.editor.accent
        return VStack(spacing: 0) {
            if let entry = model.selectedTreeFileEntry {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(entry.path)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    StatusBadgePill(text: commit.shortHash, tint: accent)
                    if !entry.formattedSize.isEmpty {
                        Text(entry.formattedSize)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 6)

                    GlassPillSegmentedControl(
                        options: HistoricalFilePreviewMode.allCases,
                        selection: Binding(
                            get: { model.selectedTreePreviewMode },
                            set: { model.setSelectedTreePreviewMode($0) }
                        ),
                        label: { $0.title(in: lang) },
                        size: .compact
                    )

                    GlassCircleIconButton(
                        symbol: "clock.arrow.circlepath",
                        size: 24,
                        iconSize: 10.5,
                        help: lang.t("查看文件历史", "View File History")
                    ) {
                        model.openFileHistory(path: entry.path, revision: commit.hash)
                    }

                    GlassCircleIconButton(
                        symbol: "text.alignleft",
                        size: 24,
                        iconSize: 10.5,
                        help: lang.t("查看逐行追溯 (Blame)", "View Blame")
                    ) {
                        model.openFileBlame(path: entry.path, revision: commit.hash)
                    }

                    GlassCircleIconButton(
                        symbol: "doc.on.doc",
                        size: 24,
                        iconSize: 10.5,
                        help: lang.t("复制文件内容", "Copy File Content")
                    ) {
                        Task {
                            do {
                                let content = try await GitService.fileContent(
                                    at: model.repository.path,
                                    revision: commit.hash,
                                    filePath: entry.path
                                )
                                if content.isBinary {
                                    model.copyToClipboard(commit.hash, label: lang.t("二进制文件，已复制 Hash", "Binary file; copied hash"))
                                } else {
                                    model.copyToClipboard(content.text, label: lang.t("已复制文件内容", "Copied file content"))
                                }
                            } catch {
                                model.copyToClipboard(entry.path, label: lang.t("读取失败，已复制路径", "Read failed; copied path"))
                            }
                        }
                    }

                    GlassCircleIconButton(
                        symbol: "square.and.arrow.down",
                        size: 24,
                        iconSize: 10.5,
                        help: lang.t("导出到本地...", "Export...")
                    ) {
                        Task { await model.exportHistoricalFile(revision: commit.hash, filePath: entry.path) }
                    }

                    GlassCircleIconButton(
                        symbol: "arrow.uturn.backward",
                        size: 24,
                        iconSize: 10.5,
                        tint: Color(hex: 0xF59E0B),
                        help: lang.t("恢复到此版本...", "Restore to This Version...")
                    ) {
                        requestRestoreHistoricalFile(commit: commit, filePath: entry.path)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                GlassHairlineDivider()

                if model.selectedTreePreviewMode == .source {
                    HistoricalCodeView(
                        content: model.selectedTreeFileContent,
                        isLoading: model.isLoadingTreeFilePreview
                    )
                } else {
                    DiffView(
                        files: model.selectedTreeFileDiff,
                        isLoading: model.isLoadingTreeFilePreview,
                        headerTitle: nil,
                        mode: .readOnly,
                        imageSource: ImageDiffService.isSupportedImagePath(entry.path)
                            ? ImageDiffSource(
                                repoPath: model.repository.path,
                                oldPath: nil,
                                newPath: entry.path,
                                oldRef: .revision(commit.hash),
                                newRef: .workingTree
                            )
                            : nil
                    )
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("从左侧完整文件树选择任意文件", "Select any file from the repository tree"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Text(lang.t("无需切换分支即可预览源码、对比当前工作区、导出或单文件恢复", "Preview source, diff against working tree, export, or restore without switching branches"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .glassCard(cornerRadius: 16, padding: 0)
    }

    private func inlineTwoCommitComparePane(base: GitCommit, target: GitCommit) -> some View {
        let accent = GitXTheme.editor.accent
        let allFiles = model.inlineCompareSummary?.files ?? []
        let trimmed = model.inlineCompareFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = trimmed.isEmpty
            ? allFiles
            : allFiles.filter { $0.path.lowercased().contains(trimmed) || ($0.oldPath?.lowercased().contains(trimmed) ?? false) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                Text(lang.t("双提交对比", "Commit Comparison"))
                    .font(.system(size: 12.5, weight: .bold))
                Spacer(minLength: 4)
                GlassCircleIconButton(
                    symbol: "arrow.left.arrow.right",
                    size: 22,
                    iconSize: 9.5,
                    help: lang.t("交换 Base 与 Target", "Swap Base and Target")
                ) {
                    model.swapInlineComparedCommits()
                }
                GlassCircleIconButton(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    size: 22,
                    iconSize: 9.5,
                    help: lang.t("在独立对比窗口中展开", "Open in Compare Sheet")
                ) {
                    model.openInlineComparisonInSheet()
                }
                GlassCircleIconButton(
                    symbol: "xmark",
                    size: 22,
                    iconSize: 9.5,
                    help: lang.t("退出双提交对比", "Exit Comparison")
                ) {
                    model.clearInlineCommitComparison()
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    StatusBadgePill(text: lang.t("基准", "Base"), tint: Color(hex: 0x8B5CF6), filled: true)
                    Text(base.shortHash)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    Text(base.subject)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    StatusBadgePill(text: lang.t("对比", "Target"), tint: accent, filled: true)
                    Text(target.shortHash)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    Text(target.subject)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let summary = model.inlineCompareSummary {
                HStack(spacing: 6) {
                    StatusBadgePill(text: lang.t("\(summary.files.count) 个文件", "\(summary.files.count) file(s)"), tint: accent)
                    if summary.totalAdditions > 0 {
                        StatusBadgePill(text: "+\(summary.totalAdditions)", tint: Color(hex: 0x10B981))
                    }
                    if summary.totalDeletions > 0 {
                        StatusBadgePill(text: "-\(summary.totalDeletions)", tint: Color(hex: 0xEF4444))
                    }
                    if summary.commitsAhead.count > 0 || summary.commitsBehindCount > 0 {
                        StatusBadgePill(text: "↑\(summary.commitsAhead.count) ↓\(summary.commitsBehindCount)", tint: Color(hex: 0x8B5CF6))
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField(lang.t("过滤差异文件...", "Filter changed files..."), text: $model.inlineCompareFilterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !model.inlineCompareFilterText.isEmpty {
                    Button {
                        model.inlineCompareFilterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .glassFieldSurface(cornerRadius: 8)

            Divider()

            if model.isLoadingInlineCompare && model.inlineCompareSummary == nil {
                ProgressView(lang.t("正在计算差异...", "Computing diff..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                Text(allFiles.isEmpty
                     ? lang.t("这两次提交之间没有代码差异", "No differences between these commits")
                     : lang.t("没有匹配的文件", "No matching files"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { file in
                            let isSelected = model.inlineCompareSelectedFile?.id == file.id
                            let statusColor: Color = {
                                switch file.status {
                                case "A": return Color(hex: 0x10B981)
                                case "D": return Color(hex: 0xEF4444)
                                case "R", "C": return Color(hex: 0x8B5CF6)
                                default: return Color(hex: 0xF59E0B)
                                }
                            }()
                            HStack(spacing: 6) {
                                Text(file.status)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(statusColor)
                                    .frame(width: 14)
                                Text(file.path)
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                if file.isBinary {
                                    Text("Bin")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                } else {
                                    if file.additions > 0 {
                                        Text("+\(file.additions)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Color(hex: 0x10B981))
                                    }
                                    if file.deletions > 0 {
                                        Text("-\(file.deletions)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Color(hex: 0xEF4444))
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(isSelected ? accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                model.selectInlineCompareFile(file)
                            }
                            .glassActions {
                                Button(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath") {
                                    model.openFileHistory(path: file.path, revision: target.hash)
                                }
                                if file.status != "D" {
                                    Button(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft") {
                                        model.openFileBlame(path: file.path, revision: target.hash)
                                    }
                                }
                                Divider()
                                Button(lang.t("复制相对路径", "Copy Relative Path"), systemImage: "link") {
                                    model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func requestRestoreHistoricalFile(commit: GitCommit, filePath: String) {
        confirmDialog = GlassConfirmDialogData(
            title: lang.t("恢复文件到历史版本", "Restore File to Historical Version"),
            subtitle: "\(commit.shortHash) · \((filePath as NSString).lastPathComponent)",
            message: lang.t(
                "将工作区文件「\(filePath)」还原为提交 \(commit.shortHash) 的版本，当前未提交修改会被覆盖（暂存区不受影响）。",
                "Restore working tree file \"\(filePath)\" to commit \(commit.shortHash). Uncommitted working tree changes will be overwritten (index is preserved)."
            ),
            confirmTitle: lang.t("确认恢复", "Restore"),
            symbol: "arrow.uturn.backward.circle.fill",
            accentIndex: 0,
            isDestructive: true
        ) {
            Task {
                await model.restoreFileFromCommit(filePath: filePath, fromRevision: commit.hash)
            }
        }
    }
}

private struct HistoryCommitRowHoverWrapper<Content: View>: View {
    let isSelected: Bool
    let accentColor: Color
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        content
            .background(
                isSelected
                    ? accentColor.opacity(0.14)
                    : (isHovered ? GitXTheme.subtleFill(scheme: scheme).opacity(0.7) : Color.clear)
            )
            .onHover { isHovered = $0 }
    }
}

struct HistoryGraphScrollView<Content: View>: View {
    let jump: HistoryJump?
    @State private var hasLayout = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                // A yield alone can run before a newly mounted lazy graph has row IDs.
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.containerSize.height > 0 && geometry.contentSize.height > 0
                } action: { _, ready in
                    hasLayout = ready
                }
                .task(id: hasLayout ? jump?.id : nil) {
                    guard hasLayout, let jump, !Task.isCancelled else { return }
                    proxy.scrollTo(jump.hash, anchor: .center)
                }
        }
    }
}

struct HistoryPaneFocusSwitcher: View {
    @Binding var focus: GlassSplitFocus
    var compact: Bool = false

    @Namespace private var namespace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var hoveredFocus: GlassSplitFocus?

    private func symbol(for option: GlassSplitFocus) -> String {
        switch option {
        case .firstOnly: return "rectangle.tophalf.inset.filled"
        case .both: return "rectangle.split.1x2"
        case .secondOnly: return "rectangle.bottomhalf.inset.filled"
        }
    }

    private func helpText(for option: GlassSplitFocus) -> String {
        switch option {
        case .firstOnly: return lang.t("仅显示提交图", "Commit Graph Only")
        case .both: return lang.t("上下分栏显示", "Split View")
        case .secondOnly: return lang.t("仅显示变更文件与 Diff", "Details & Diff Only")
        }
    }

    var body: some View {
        let controlHeight: CGFloat = compact ? 27 : 32
        let buttonWidth: CGFloat = compact ? 24 : 27
        let buttonHeight: CGFloat = compact ? 21 : 24
        let iconSize: CGFloat = compact ? 11 : 12

        HStack(spacing: 2) {
            ForEach(GlassSplitFocus.allCases) { option in
                let isSelected = focus == option
                let isHovered = hoveredFocus == option

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        focus = option
                    }
                } label: {
                    Image(systemName: symbol(for: option))
                        .font(.system(size: iconSize, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? (GitXTheme.editor.foreground)
                                : (isHovered ? GitXTheme.editor.foreground.opacity(0.85) : GitXTheme.editor.secondary)
                        )
                        .frame(width: buttonWidth, height: buttonHeight)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(GitXTheme.editor.canvas)
                                    .shadow(
                                        color: Color.black.opacity(scheme == .dark ? 0.25 : 0.08),
                                        radius: 4,
                                        x: 0,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "history-pane-focus", in: namespace)
                            } else if isHovered {
                                Capsule(style: .continuous)
                                    .fill(GitXTheme.subtleFill(scheme: scheme))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(helpText(for: option))
                .onHover { hovering in
                    if hovering {
                        hoveredFocus = option
                    } else if hoveredFocus == option {
                        hoveredFocus = nil
                    }
                }
            }
        }
        .padding(.horizontal, compact ? 3 : 4)
        .frame(height: controlHeight)
        .background {
            Capsule(style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                }
        }
        .fixedSize()
    }
}
