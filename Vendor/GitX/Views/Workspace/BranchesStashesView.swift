import AppKit
import SwiftUI

struct BranchesStashesView: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private var sortedWorktrees: [GitWorktree] {
        model.worktrees.sorted { lhs, rhs in
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            return lhs.directoryName.localizedStandardCompare(rhs.directoryName) == .orderedAscending
        }
    }

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 760

            VStack(spacing: 12) {
                HStack(spacing: isCompact ? 6 : 10) {
                    GlassPillSegmentedControl(
                        options: BranchesSubTab.allCases,
                        selection: $model.branchesSubTab,
                        label: { tab in
                            switch tab {
                            case .branches: return "\(tab.title(in: lang)) (\(model.branches.count))"
                            case .stashes: return "\(tab.title(in: lang)) (\(model.stashes.count))"
                            case .tags: return "\(tab.title(in: lang)) (\(model.tags.count))"
                            case .worktrees: return "\(tab.title(in: lang)) (\(model.worktrees.count))"
                            case .remotes: return "\(tab.title(in: lang)) (\(model.remotes.count))"
                            }
                        },
                        size: isCompact ? .compact : .regular
                    )
                    Spacer(minLength: 4)

                    switch model.branchesSubTab {
                    case .branches:
                        Button {
                            model.openDefaultCompare()
                        } label: {
                            Label(lang.t("对比分支", "Compare"), systemImage: "arrow.left.arrow.right")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .regular))

                        Button {
                            Task { await model.cleanMergedBranches() }
                        } label: {
                            Label(lang.t("清理已合并分支", "Clean Merged"), systemImage: "sparkles")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .regular))

                        Button {
                            model.openCreateBranchSheet()
                        } label: {
                            Label(lang.t("新建分支", "New Branch"), systemImage: "plus")
                        }
                        .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: isCompact ? .compact : .regular))

                    case .stashes:
                        Button {
                            model.showSaveStashSheet = true
                        } label: {
                            Label(lang.t("新建贮藏", "New Stash"), systemImage: "archivebox.fill")
                        }
                        .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: isCompact ? .compact : .regular))

                    case .tags:
                        Button {
                            model.tagTargetHash = nil
                            model.showCreateTagSheet = true
                        } label: {
                            Label(lang.t("新建标签", "New Tag"), systemImage: "tag.fill")
                        }
                        .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: isCompact ? .compact : .regular))

                    case .worktrees:
                        Button {
                            Task { await model.pruneWorktrees() }
                        } label: {
                            let label = model.prunableWorktreesCount > 0
                                ? lang.t("清理失效 (\(model.prunableWorktreesCount))", "Prune (\(model.prunableWorktreesCount))")
                                : lang.t("清理失效", "Prune")
                            Label(label, systemImage: "trash.slash")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .regular))

                        Button {
                            model.worktreeStartPoint = nil
                            model.worktreePresetBranch = nil
                            model.showCreateWorktreeSheet = true
                        } label: {
                            Label(lang.t("新建工作树", "New Worktree"), systemImage: "plus.rectangle.on.folder")
                        }
                        .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: isCompact ? .compact : .regular))

                    case .remotes:
                        Button {
                            model.showRepoSettingsSheet = true
                        } label: {
                            Label(lang.t("管理远端与设置", "Manage Remotes & Settings"), systemImage: "gearshape")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: isCompact ? .compact : .regular))
                    }
                }
                .padding(.horizontal, 16)

                Group {
                    switch model.branchesSubTab {
                    case .branches:
                        branchesContent
                    case .stashes:
                        stashesContent
                    case .tags:
                        tagsContent
                    case .worktrees:
                        worktreesContent
                    case .remotes:
                        remotesContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            .frame(width: max(1, geo.size.width), height: max(1, geo.size.height), alignment: .topLeading)
        }
        .task {
            await model.loadBranchesAndMeta()
        }
    }

    private var branchesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(lang.t("本地分支 (\(model.localBranches.count))", "Local Branches (\(model.localBranches.count))"))
                        .font(.system(size: 13.5, weight: .semibold))
                    ForEach(model.localBranches) { branch in
                        branchRow(branch)
                    }
                }
                .glassCard(cornerRadius: 16, padding: 14)

                if !model.remoteBranches.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(lang.t("远程分支 (\(model.remoteBranches.count))", "Remote Branches (\(model.remoteBranches.count))"))
                            .font(.system(size: 13.5, weight: .semibold))
                        ForEach(model.remoteBranches) { branch in
                            branchRow(branch)
                        }
                    }
                    .glassCard(cornerRadius: 16, padding: 14)
                }
            }
        }
    }

    private func branchRow(_ branch: GitBranch) -> some View {
        let occupied = (!branch.isRemote && !branch.isCurrent) ? model.worktreeByBranch[branch.name] : nil

        return HoverableListSurface(isHighlighted: branch.isCurrent, cornerRadius: 11) {
            HStack(spacing: 10) {
                Image(systemName: branch.isRemote ? "cloud" : (branch.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch"))
                    .font(.system(size: 13.5))
                    .foregroundStyle(branch.isCurrent ? Color(hex: 0x10B981) : (branch.isRemote ? Color(hex: 0x8B5CF6) : .secondary))
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(branch.name)
                            .font(.system(size: 13, weight: branch.isCurrent ? .bold : .medium))
                        if branch.isCurrent {
                            StatusBadgePill(text: lang.t("当前", "Current"), tint: Color(hex: 0x10B981), filled: true)
                        }
                        if let occupied {
                            StatusBadgePill(text: lang.t("工作树", "Worktree"), icon: "rectangle.stack", tint: Color(hex: 0x0EA5E9))
                                .help(occupied.abbreviatedPath)
                        }
                        if branch.ahead > 0 {
                            StatusBadgePill(text: "↑\(branch.ahead)", tint: Color(hex: 0x3B82F6))
                        }
                        if branch.behind > 0 {
                            StatusBadgePill(text: "↓\(branch.behind)", tint: Color(hex: 0x8B5CF6))
                        }
                    }
                    Text("\(branch.lastCommitHash) · \(branch.lastCommitSubject)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if branch.isRemote { Task { await model.activateRemote(branch) } }
                }
                Spacer()

                Text(DateDisplay.relativeString(from: branch.lastCommitDate, language: lang))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                if !branch.isCurrent {
                    if let occupied {
                        Button(lang.t("前往工作树", "Open Worktree")) {
                            Task { _ = await store.openWorktree(occupied, from: model.repository, inNewWindow: false) }
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0x0EA5E9), size: .compact))
                    } else {
                        Button(branch.isRemote ? lang.t("切换或跟踪", "Switch or Track") : lang.t("切换", "Checkout")) {
                            Task {
                                if branch.isRemote { await model.activateRemote(branch) }
                                else { await model.checkoutBranch(branch.name) }
                            }
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                    }

                    Button(lang.t("合并到当前", "Merge")) {
                        Task { await model.mergeBranch(branch.name) }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                    GlassCircleIconButton(
                        symbol: "rectangle.stack.badge.plus",
                        size: 26,
                        iconSize: 11,
                        help: lang.t("基于此分支新建工作树", "New Worktree from Branch")
                    ) {
                        model.worktreeStartPoint = nil
                        model.worktreePresetBranch = branch
                        model.showCreateWorktreeSheet = true
                    }

                    if !branch.isRemote {
                        GlassCircleIconButton(
                            symbol: "trash",
                            size: 26,
                            iconSize: 11,
                            isDestructive: true,
                            help: lang.t("删除本地分支", "Delete Local Branch")
                        ) {
                            Task { await model.deleteBranch(branch.name) }
                        }
                    }
                } else {
                    GlassCircleIconButton(
                        symbol: "rectangle.stack.badge.plus",
                        size: 26,
                        iconSize: 11,
                        help: lang.t("基于此分支新建工作树", "New Worktree from Branch")
                    ) {
                        model.worktreeStartPoint = nil
                        model.worktreePresetBranch = branch
                        model.showCreateWorktreeSheet = true
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .glassActions {
            if let occupied {
                Button(lang.t("跳转到所在工作树", "Open Worktree"), systemImage: "rectangle.stack") {
                    Task { _ = await store.openWorktree(occupied, from: model.repository, inNewWindow: false) }
                }
            } else if !branch.isCurrent {
                if branch.isRemote {
                    Button(lang.t("基于远程分支新建并跟踪…", "New Tracking Branch…"), systemImage: "plus.circle") {
                        model.openCreateBranchSheet(from: .remote(branch))
                    }
                    Button(lang.t("检出远程分支（分离 HEAD）", "Checkout Remote (Detached HEAD)"), systemImage: "arrow.triangle.branch") {
                        Task { await model.checkoutDetached(branch) }
                    }
                } else {
                    Button(lang.t("切换到此分支", "Checkout Branch"), systemImage: "arrow.triangle.branch") {
                        Task { await model.checkoutBranch(branch.name) }
                    }
                }
            }
            Button(lang.t("基于此分支新建工作树...", "New Worktree from Branch..."), systemImage: "plus.rectangle.on.rectangle") {
                model.worktreeStartPoint = nil
                model.worktreePresetBranch = branch
                model.showCreateWorktreeSheet = true
            }
            if !branch.isCurrent {
                Button(lang.t("合并到当前分支", "Merge into Current Branch"), systemImage: "arrow.triangle.merge") {
                    Task { await model.mergeBranch(branch.name) }
                }
                Button(lang.t("变基当前分支到此分支", "Rebase Current Branch onto This"), systemImage: "arrow.triangle.swap") {
                    Task { await model.rebaseOnto(branchName: branch.name, autoStash: !model.changes.isEmpty) }
                }
                Button(lang.t("交互式变基到此分支…", "Interactive Rebase onto This…"), systemImage: "list.bullet.indent") {
                    model.openInteractiveRebase(baseRef: branch.name, displayName: branch.name)
                }
            }
            Divider()
            GlassSubmenu(lang.t("版本对比", "Compare"), icon: "arrow.triangle.branch") {
                if !branch.isCurrent {
                    Button(lang.t("与当前分支对比", "Compare with Current Branch"), systemImage: "arrow.left.arrow.right") {
                        model.openCompare(
                            base: .head(branchName: model.statusSummary.currentBranch),
                            target: .branch(branch),
                            mode: .threeDot
                        )
                    }
                } else if let upstream = branch.upstream, !upstream.isEmpty,
                          let remoteBranch = model.remoteBranches.first(where: { $0.name == upstream }) {
                    Button(lang.t("与上游分支 (\(upstream)) 对比", "Compare with Upstream (\(upstream))"), systemImage: "arrow.left.arrow.right") {
                        model.openCompare(
                            base: .branch(remoteBranch),
                            target: .branch(branch),
                            mode: .twoDot
                        )
                    }
                }
                Button(lang.t("与当前工作区对比", "Compare with Working Tree"), systemImage: "rectangle.split.2x1") {
                    model.openCompare(
                        base: .branch(branch),
                        target: .workingTree(),
                        mode: .twoDot
                    )
                }
                Divider()
                Button(lang.t("设为对比基准 (Base)", "Pin as Compare Base"), systemImage: "pin") {
                    model.pinCompareBase(.branch(branch))
                }
                if let pinned = model.pinnedCompareBase, pinned.id != CompareEndpoint.branch(branch).id {
                    Button(lang.t("与基准「\(pinned.displayName)」对比", "Compare with \"\(pinned.displayName)\""), systemImage: "arrow.left.arrow.right") {
                        model.compareAgainstPinnedBase(.branch(branch), mode: .twoDot)
                    }
                }
            }
            if !branch.isCurrent && !branch.isRemote {
                Divider()
                Button(lang.t("删除本地分支", "Delete Local Branch"), systemImage: "trash", role: .destructive) {
                    Task { await model.deleteBranch(branch.name) }
                }
            }
        }
    }

    private var stashesContent: some View {
        GlassSplitView(
            axis: .horizontal,
            sizing: .fixedFirst(defaultSize: 310, maxFirst: 420),
            minFirst: WorkspaceLayoutMetrics.branchesLeftMinWidth,
            minSecond: WorkspaceLayoutMetrics.branchesRightMinWidth,
            spacing: 12,
            accentColor: GitXTheme.accentColor(for: model.repository.accentIndex)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if model.stashes.isEmpty {
                    Text(lang.t("当前没有保存的贮藏", "No stashes saved"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(model.stashes) { stash in
                                let isSelected = model.selectedStash?.ref == stash.ref
                                HoverableListSurface(
                                    isHighlighted: isSelected,
                                    accentTint: GitXTheme.accentColor(for: model.repository.accentIndex),
                                    cornerRadius: 12
                                ) {
                                    VStack(alignment: .leading, spacing: 7) {
                                        HStack {
                                            Text(stash.ref)
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                .foregroundStyle(Color(hex: 0x8B5CF6))
                                            Spacer()
                                            Text(DateDisplay.relativeString(from: stash.date, language: lang))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.tertiary)
                                        }
                                        Text(stash.message)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(2)
                                        HStack(spacing: 7) {
                                            Button(lang.t("应用", "Apply")) { Task { await model.applyStash(stash) } }
                                                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                                            Button(lang.t("弹出", "Pop")) { Task { await model.popStash(stash) } }
                                                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .compact))
                                            Spacer()
                                            GlassCircleIconButton(
                                                symbol: "trash",
                                                size: 26,
                                                iconSize: 11,
                                                isDestructive: true,
                                                help: lang.t("删除贮藏", "Drop Stash")
                                            ) {
                                                Task { await model.dropStash(stash) }
                                            }
                                        }
                                    }
                                    .padding(11)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Task { await model.selectStash(stash) }
                                }
                                .glassActions {
                                    Button(lang.t("与当前工作区对比", "Compare with Working Tree"), systemImage: "rectangle.split.2x1") {
                                        model.openCompare(base: .stash(stash), target: .workingTree(), mode: .twoDot)
                                    }
                                    Divider()
                                    Button(lang.t("应用贮藏 (Apply)", "Apply Stash"), systemImage: "square.and.arrow.down") { Task { await model.applyStash(stash) } }
                                    Button(lang.t("弹出贮藏 (Pop)", "Pop Stash"), systemImage: "arrow.up.bin") { Task { await model.popStash(stash) } }
                                    Divider()
                                    Button(lang.t("删除贮藏 (Drop)", "Drop Stash"), systemImage: "trash", role: .destructive) { Task { await model.dropStash(stash) } }
                                }
                            }
                        }
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 12)
        } second: {
            DiffView(
                files: model.selectedStashDiffFiles,
                headerTitle: model.selectedStash.map { "\($0.ref) · \($0.message)" },
                mode: .readOnly,
                imageSource: {
                    guard let stash = model.selectedStash,
                          model.selectedStashDiffFiles.count == 1,
                          let onlyFile = model.selectedStashDiffFiles.first,
                          onlyFile.isBinary,
                          ImageDiffService.isSupportedImagePath(onlyFile.newPath) else {
                        return nil
                    }
                    return ImageDiffSource(
                        repoPath: model.repository.path,
                        oldPath: onlyFile.oldPath,
                        newPath: onlyFile.newPath,
                        oldRef: .revision("\(stash.ref)^1"),
                        newRef: .revision(stash.ref)
                    )
                }()
            )
        }
    }

    private var tagsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if model.tags.isEmpty {
                    Text(lang.t("暂无标签", "No tags yet"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ForEach(model.tags) { tag in
                        HoverableListSurface(isHighlighted: false, cornerRadius: 11) {
                            HStack(spacing: 10) {
                                Image(systemName: "tag.fill")
                                    .foregroundStyle(Color(hex: 0xF59E0B))
                                VStack(alignment: .leading, spacing: 2.5) {
                                    HStack(spacing: 6) {
                                        Text(tag.name)
                                            .font(.system(size: 13, weight: .bold))
                                        Text(tag.targetHash)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    if !tag.message.isEmpty {
                                        Text(tag.message)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(DateDisplay.relativeString(from: tag.date, language: lang))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                Button(lang.t("推送", "Push")) {
                                    Task { await model.pushTag(tag.name) }
                                }
                                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                                GlassCircleIconButton(
                                    symbol: "trash",
                                    size: 26,
                                    iconSize: 11,
                                    isDestructive: true,
                                    help: lang.t("删除标签", "Delete Tag")
                                ) {
                                    Task { await model.deleteTag(tag.name) }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                        }
                        .glassActions {
                            Button(lang.t("与当前分支对比", "Compare with Current Branch"), systemImage: "arrow.left.arrow.right") {
                                model.openCompare(
                                    base: .tag(tag),
                                    target: .head(branchName: model.statusSummary.currentBranch),
                                    mode: .twoDot
                                )
                            }
                            Button(lang.t("与当前工作区对比", "Compare with Working Tree"), systemImage: "rectangle.split.2x1") {
                                model.openCompare(
                                    base: .tag(tag),
                                    target: .workingTree(),
                                    mode: .twoDot
                                )
                            }
                            Divider()
                            Button(lang.t("设为对比基准 (Base)", "Pin as Compare Base"), systemImage: "pin") {
                                model.pinCompareBase(.tag(tag))
                            }
                            if let pinned = model.pinnedCompareBase, pinned.id != CompareEndpoint.tag(tag).id {
                                Button(lang.t("与基准「\(pinned.displayName)」对比", "Compare with \"\(pinned.displayName)\""), systemImage: "arrow.left.arrow.right") {
                                    model.compareAgainstPinnedBase(.tag(tag), mode: .twoDot)
                                }
                            }
                            Divider()
                            Button(lang.t("推送标签", "Push Tag"), systemImage: "arrow.up.circle") { Task { await model.pushTag(tag.name) } }
                            Button(lang.t("删除标签", "Delete Tag"), systemImage: "trash", role: .destructive) { Task { await model.deleteTag(tag.name) } }
                        }
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 14)
        }
    }

    private var worktreesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if sortedWorktrees.isEmpty {
                    Text(lang.t("未检测到工作树记录", "No worktrees found"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ForEach(sortedWorktrees) { worktree in
                        worktreeRow(worktree)
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 14)
        }
    }

    private func worktreeRow(_ worktree: GitWorktree) -> some View {
        let iconName: String = worktree.isPrunable
            ? "exclamationmark.triangle.fill"
            : (worktree.isMain ? "house.fill" : "rectangle.stack.fill")
        let iconTint: Color = worktree.isPrunable
            ? Color(hex: 0xF59E0B)
            : (worktree.isMain ? Color(hex: 0x10B981) : Color(hex: 0x0EA5E9))

        return HoverableListSurface(
            isHighlighted: worktree.isCurrent,
            accentTint: worktree.isCurrent ? Color(hex: 0x10B981) : nil,
            cornerRadius: 12
        ) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(iconTint.opacity(scheme == .dark ? 0.20 : 0.12))
                        .frame(width: 30, height: 30)
                    Image(systemName: iconName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(iconTint)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(worktree.displayTitle)
                            .font(.system(size: 13, weight: worktree.isCurrent ? .bold : .semibold))
                            .lineLimit(1)

                        if worktree.isMain {
                            StatusBadgePill(text: lang.t("主工作树", "Main"), tint: Color(hex: 0x10B981))
                        }
                        if worktree.isCurrent {
                            StatusBadgePill(text: lang.t("当前", "Current"), tint: Color(hex: 0x10B981), filled: true)
                        }
                        if worktree.isLocked {
                            StatusBadgePill(text: lang.t("已锁定", "Locked"), icon: "lock.fill", tint: Color(hex: 0xF59E0B))
                                .help(worktree.lockReason ?? lang.t("此工作树已锁定", "This worktree is locked"))
                        }
                        if worktree.isPrunable {
                            StatusBadgePill(text: lang.t("目录已丢失", "Missing"), tint: Color(hex: 0xEF4444))
                                .help(worktree.prunableReason ?? lang.t("本地目录不存在，可点击清理失效", "Directory missing; prune to clean up"))
                        } else if let dirty = worktree.dirtyCount {
                            if dirty > 0 {
                                StatusBadgePill(text: lang.t("\(dirty) 处改动", "\(dirty) dirty"), tint: Color(hex: 0xF06A4E))
                            } else {
                                StatusBadgePill(text: lang.t("干净", "Clean"), tint: Color(hex: 0x10B981))
                            }
                        }
                        if worktree.aheadCount > 0 {
                            StatusBadgePill(text: "↑\(worktree.aheadCount)", tint: Color(hex: 0x3B82F6))
                        }
                        if worktree.behindCount > 0 {
                            StatusBadgePill(text: "↓\(worktree.behindCount)", tint: Color(hex: 0x8B5CF6))
                        }
                    }

                    HStack(spacing: 8) {
                        Text(worktree.abbreviatedPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !worktree.shortHash.isEmpty {
                            Text(worktree.shortHash)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Spacer(minLength: 8)

                if !worktree.isCurrent && !worktree.isPrunable && !worktree.isBare {
                    Button(lang.t("打开", "Open")) {
                        Task { _ = await store.openWorktree(worktree, from: model.repository, inNewWindow: false) }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                }

                if worktree.existsOnDisk {
                    GlassCircleIconButton(
                        symbol: "folder",
                        size: 26,
                        iconSize: 11,
                        help: store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程目录","Open Remote Folder")
                    ) {
                        revealWorktreeInFinder(worktree)
                    }

                    if store.installedRepositoryApps.contains(where: { $0.app == .terminal }) {
                        GlassCircleIconButton(
                            symbol: "terminal",
                            size: 26,
                            iconSize: 11,
                            help: lang.t("在终端中打开", "Open in Terminal")
                        ) {
                            store.openDirectory(worktree.path, in: .terminal)
                        }
                    }
                }

                GlassMenuAnchorButton(
                    alignTrailing: true,
                    helpText: lang.t("更多操作", "More Actions"),
                    content: { worktreeMenuContent(worktree) }
                ) { isHovered, isOpen in
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle((isHovered || isOpen) ? Color.primary : Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            (isHovered || isOpen) ? GitXTheme.subtleFill(scheme: scheme) : Color.clear,
                            in: Circle()
                        )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .glassContextMenu { worktreeMenuContent(worktree) }
    }

    private func worktreeMenuContent(_ worktree: GitWorktree) -> GlassContextMenuContent {
        var entries: [GlassMenuEntry] = []

        if !worktree.isPrunable && !worktree.isBare {
            if !worktree.isCurrent {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("在当前窗口打开", "Open in Current Window"),
                    icon: "rectangle.stack",
                    tint: Color(hex: 0x0EA5E9),
                    action: {
                        Task { _ = await store.openWorktree(worktree, from: model.repository, inNewWindow: false) }
                    }
                )))
            }
            entries.append(.action(GlassMenuAction(
                title: lang.t("在新窗口打开", "Open in New Window"),
                icon: "macwindow.badge.plus",
                tint: Color(hex: 0x3B82F6),
                action: {
                    Task {
                        if let sessionId = await store.openWorktree(worktree, from: model.repository, inNewWindow: true) {
                            store.presentWindow(sessionId)
                        }
                    }
                }
            )))
        }

        if worktree.existsOnDisk {
            entries.append(.action(GlassMenuAction(
                title: store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程目录","Open Remote Folder"),
                icon: "folder",
                tint: Color(hex: 0x64748B),
                action: { revealWorktreeInFinder(worktree) }
            )))
            entries += RepositoryExternalAppActions.glassEntries(path: worktree.path, store: store, lang: lang)
        }

        entries.append(.action(GlassMenuAction(
            title: lang.t("复制路径", "Copy Path"),
            icon: "doc.on.doc",
            tint: Color(hex: 0x64748B),
            action: {
                model.copyToClipboard(SSHGitRoute.path(worktree.path), label: lang.t("已复制工作树路径", "Copied worktree path"))
            }
        )))

        if !worktree.isMain {
            entries.append(.divider())

            if worktree.isLocked {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("解锁工作树", "Unlock Worktree"),
                    icon: "lock.open",
                    tint: Color(hex: 0x10B981),
                    action: {
                        Task { await model.unlockWorktree(worktree) }
                    }
                )))
            } else {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("锁定工作树...", "Lock Worktree..."),
                    icon: "lock.fill",
                    tint: Color(hex: 0xF59E0B),
                    action: {
                        model.pendingLockWorktree = worktree
                    }
                )))
            }

            if !worktree.isPrunable {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("移动目录...", "Move Directory..."),
                    icon: "folder.badge.gearshape",
                    tint: Color(hex: 0x8B5CF6),
                    action: {
                        promptMoveWorktree(worktree)
                    }
                )))
            }

            entries.append(.divider())

            entries.append(.action(GlassMenuAction(
                title: lang.t("移除工作树...", "Remove Worktree..."),
                icon: "trash",
                tint: Color(hex: 0xEF4444),
                isDestructive: true,
                action: {
                    model.pendingRemoveWorktree = worktree
                }
            )))
        }

        return GlassContextMenuContent(
            header: GlassMenuHeader(
                title: worktree.displayTitle,
                subtitle: worktree.abbreviatedPath,
                badgeText: worktree.isMain ? lang.t("主", "Main") : (worktree.isLocked ? lang.t("锁定", "Locked") : nil),
                badgeTint: worktree.isMain ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B),
                icon: .symbol(worktree.isMain ? "house.fill" : "rectangle.stack.fill", worktree.isMain ? Color(hex: 0x10B981) : Color(hex: 0x0EA5E9))
            ),
            width: 248,
            entries: entries
        )
    }

    private func revealWorktreeInFinder(_ worktree: GitWorktree) {
        if store.sshRoute != nil { store.activeSession.host?.onRemoteDirectory?(SSHGitRoute.path(worktree.path),false); return }
        guard FileManager.default.fileExists(atPath: worktree.path) else {
            store.showToast(lang.t("本地目录不存在：\(worktree.path)", "Directory does not exist: \(worktree.path)"), isError: true)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: worktree.path)])
    }

    private func promptMoveWorktree(_ worktree: GitWorktree) {
        if store.sshRoute != nil {
            guard let path = store.askSSHPath(lang.t("移动工作树","Move Worktree"),initial:SSHGitRoute.path(worktree.path)),path != worktree.path else { return }
            Task { await model.moveWorktree(worktree,to:path) }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = lang.t("移动到此目录", "Move Here")
        panel.message = lang.t("选择存放该工作树的新父目录", "Choose a new parent folder for this worktree")
        panel.directoryURL = URL(fileURLWithPath: worktree.path).deletingLastPathComponent()

        guard panel.runModal() == .OK, let parentURL = panel.url else { return }
        let destination = parentURL.appendingPathComponent(worktree.directoryName).standardizedFileURL.path
        guard WorktreePathHelper.canonicalPath(destination) != WorktreePathHelper.canonicalPath(worktree.path) else { return }
        Task {
            await model.moveWorktree(worktree, to: destination)
        }
    }

    private var remotesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.remotes.isEmpty {
                    Text(lang.t("尚未配置远程仓库", "No remotes configured"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ForEach(model.remotes) { remote in
                        HoverableListSurface(isHighlighted: false, cornerRadius: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "globe")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Color(hex: 0x3B82F6))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(remote.name)
                                        .font(.system(size: 13.5, weight: .bold))
                                    Text(remote.fetchURL)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Button(lang.t("复制地址", "Copy URL")) {
                                    model.copyToClipboard(remote.fetchURL, label: lang.t("已复制远端地址", "Copied remote URL"))
                                }
                                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                                Button(lang.t("在浏览器打开", "Open in Browser")) {
                                    if let url = GitService.convertRemoteToWebURL(remote.fetchURL) {
                                        NSWorkspace.shared.open(url)
                                    } else {
                                        store.showToast(lang.t("无法转换为网页地址", "Cannot convert to web URL"), isError: true)
                                    }
                                }
                                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 1, size: .compact))
                            }
                            .padding(13)
                        }
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 14)
        }
    }
}

private struct HoverableListSurface<Content: View>: View {
    let isHighlighted: Bool
    var accentTint: Color? = nil
    var cornerRadius: CGFloat = 11
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(backgroundColor)
            }
            .overlay {
                if isHovered || (isHighlighted && accentTint != nil) {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            accentTint.flatMap { isHighlighted ? $0.opacity(0.32) : nil } ?? GitXTheme.cardBorder(scheme: scheme),
                            lineWidth: 1
                        )
                }
            }
            .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        if isHighlighted {
            if let accentTint {
                return accentTint.opacity(scheme == .dark ? 0.18 : 0.12)
            }
            return GitXTheme.subtleFill(scheme: scheme).opacity(0.95)
        }
        if isHovered {
            return GitXTheme.subtleFill(scheme: scheme).opacity(0.9)
        }
        return GitXTheme.subtleFill(scheme: scheme).opacity(0.45)
    }
}
