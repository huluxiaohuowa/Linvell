import SwiftUI

struct ChangesView: View {
    @Bindable var model: RepositoryWorkspaceModel
    var leadingInset: CGFloat = 16
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var confirmDialog: GlassConfirmDialogData?
    @State private var hoveredDropListId: UUID?
    @State private var hoveredDropUnversioned = false

    private var isChangeListMode: Bool {
        model.changesViewMode == .changelists
    }

    var body: some View {
        GlassSplitView(
            axis: .horizontal,
            sizing: .fixedFirst(defaultSize: 340, maxFirst: 490),
            minFirst: WorkspaceLayoutMetrics.changesLeftMinWidth,
            minSecond: WorkspaceLayoutMetrics.changesRightMinWidth,
            spacing: 12,
            accentColor: GitXTheme.editor.accent
        ) {
            // Left: Integrated Changes Card (mode switcher + filter + file lists) + isolated Commit Composer
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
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

                        HStack(spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                TextField(lang.t("过滤文件...", "Filter files..."), text: $model.fileFilterText)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5))
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                            }

                            Button {
                                model.setUseTreeView(!model.useTreeView)
                            } label: {
                                Image(systemName: model.useTreeView ? "list.bullet" : "folder.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(model.useTreeView ? GitXTheme.editor.accent : .secondary)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        model.useTreeView
                                            ? GitXTheme.editor.accent.opacity(scheme == .dark ? 0.20 : 0.12)
                                            : GitXTheme.subtleFill(scheme: scheme),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                model.useTreeView
                                                    ? GitXTheme.editor.accent.opacity(0.35)
                                                    : GitXTheme.cardBorder(scheme: scheme),
                                                lineWidth: 1
                                            )
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(model.useTreeView ? lang.t("切换为平铺列表", "Switch to Flat List") : lang.t("切换为目录树视图", "Switch to Tree View"))

                            if isChangeListMode {
                                Button {
                                    model.moveAfterCreatePaths = []
                                    model.showCreateChangeListSheet = true
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(GitXTheme.editor.accent)
                                        .frame(width: 28, height: 28)
                                        .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                                        }
                                }
                                .buttonStyle(.plain)
                                .help(lang.t("新建变更列表", "New Changelist"))
                            }
                        }
                    }
                    .padding(10)

                    GlassHairlineDivider()

                    // File sections (virtualized LazyVStack) + right-clickable blank area below
                    GeometryReader { scrollGeo in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    if isChangeListMode {
                                        ForEach(model.changeListSections) { section in
                                            changeListCard(section)
                                        }
                                        if !model.allUnversionedFiles.isEmpty || hoveredDropUnversioned {
                                            unversionedFilesCard
                                        }
                                    } else {
                                        fileSection(
                                            title: lang.t("已暂存 (Staged)", "Staged"),
                                            files: model.stagedFiles,
                                            treeRows: model.stagedTreeRows,
                                            staged: true,
                                            accent: Color(hex: 0x10B981),
                                            bulkTitle: lang.t("全部取消", "Unstage All"),
                                            bulkAction: { Task { await model.unstageAll() } }
                                        )

                                        fileSection(
                                            title: lang.t("未暂存 / 未跟踪", "Unstaged / Untracked"),
                                            files: model.unstagedFiles,
                                            treeRows: model.unstagedTreeRows,
                                            staged: false,
                                            accent: Color(hex: 0xF06A4E),
                                            bulkTitle: lang.t("全部暂存", "Stage All"),
                                            bulkAction: { Task { await model.stageAll() } }
                                        )
                                    }
                                }
                                .padding(8)

                                Color.clear
                                    .frame(maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                                    .glassContextMenu {
                                        changesBlankAreaMenuContent
                                    }
                            }
                            .frame(minHeight: max(0, scrollGeo.size.height), alignment: .top)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .glassCard(cornerRadius: 16, padding: 0)

                // Isolated subview so typing never re-renders file lists or DiffView
                CommitComposerView(model: model)
            }
        } second: {
            // Right: Conflict Resolver or Native Virtualized Diff Viewer
            VStack(alignment: .leading, spacing: 0) {
                if let file = model.selectedFile {
                    if file.isConflicted {
                        ConflictResolverView(model: model, file: file)
                    } else {
                        DiffView(
                            files: model.activeDiffFiles,
                            isLoading: model.isLoadingDiff,
                            headerTitle: file.path,
                            mode: isChangeListMode ? .readOnly : (model.selectedFileIsStaged ? .staged : (file.isUntracked ? .readOnly : .unstaged)),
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
                                staged: isChangeListMode ? false : model.selectedFileIsStaged
                            )
                        )
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(Color(hex: 0x10B981).opacity(0.7))
                        Text(model.changes.isEmpty ? lang.t("工作区非常干净", "Working Tree Is Clean") : lang.t("在左侧选择文件查看 Diff", "Select a file on the left to view diff"))
                            .font(.system(size: 14, weight: .semibold))
                        Text(
                            model.changes.isEmpty
                                ? lang.t("当前没有未提交的本地修改", "No uncommitted local changes")
                                : (isChangeListMode
                                    ? lang.t("可拖拽文件在不同变更列表间归类，勾选后直接提交", "Drag files between changelists and check to commit")
                                    : lang.t("支持统一/左右分栏对比，并按代码块或选中行暂存、取消暂存或回滚", "Compare unified or side-by-side, and stage, unstage, or discard hunks or selected lines"))
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassCard(cornerRadius: 16, padding: 20)
                }
            }
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, 16)
        .padding(.bottom, 14)
        .sheet(item: $confirmDialog) { data in
            GlassConfirmSheet(data: data)
        }
    }

    // MARK: - Glass Confirmation Requests

    private func requestDiscardFile(_ file: GitFileChange) {
        let isUntracked = file.isUntracked
        confirmDialog = GlassConfirmDialogData(
            title: isUntracked
                ? lang.t("移到废纸篓", "Move to Trash")
                : lang.t("丢弃本地改动", "Discard Local Changes"),
            subtitle: file.fileName,
            message: isUntracked
                ? lang.t(
                    "未跟踪文件「\(file.path)」将被移动到系统废纸篓。",
                    "Untracked file \"\(file.path)\" will be moved to Trash."
                )
                : lang.t(
                    "将还原「\(file.path)」在工作区中未暂存的修改，此操作无法撤销。",
                    "This will revert unstaged changes in \"\(file.path)\" and cannot be undone."
                ),
            confirmTitle: isUntracked
                ? lang.t("移到废纸篓", "Move to Trash")
                : lang.t("确认丢弃改动", "Discard Changes"),
            symbol: isUntracked ? "trash.fill" : "arrow.uturn.backward.circle.fill",
            accentIndex: 0,
            isDestructive: true
        ) {
            Task { await model.discardFile(file) }
        }
    }

    private func requestDiscardSection(_ section: ChangeListSection) {
        let count = section.allActiveFiles.count
        let name = section.list.displayName(in: lang)
        confirmDialog = GlassConfirmDialogData(
            title: lang.t("回滚分组改动", "Rollback Changelist"),
            subtitle: lang.t("\(name) · \(count) 个文件", "\(name) · \(count) file(s)"),
            message: lang.t(
                "变更列表「\(name)」中 \(count) 个文件的修改将被还原，未跟踪文件将被移至系统废纸篓，此操作无法撤销。",
                "Tracked modifications for \(count) file(s) in \"\(name)\" will be reverted and untracked files will be moved to Trash. This cannot be undone."
            ),
            confirmTitle: lang.t("确认丢弃全部改动", "Discard All Changes"),
            symbol: "arrow.uturn.backward.circle.fill",
            accentIndex: 0,
            isDestructive: true
        ) {
            Task { await model.discardChangeList(section) }
        }
    }

    private func requestDiscardUnversioned() {
        let count = model.allUnversionedFiles.count
        confirmDialog = GlassConfirmDialogData(
            title: lang.t("清空新增 / 未跟踪文件", "Clear Unversioned Files"),
            subtitle: lang.t("共 \(count) 个未跟踪文件", "\(count) untracked file(s)"),
            message: lang.t(
                "这 \(count) 个新增且未被 Git 跟踪的文件将被移动到系统废纸篓。",
                "These \(count) newly added untracked file(s) will be moved to Trash."
            ),
            confirmTitle: lang.t("全部移至废纸篓", "Move All to Trash"),
            symbol: "trash.fill",
            accentIndex: 0,
            isDestructive: true
        ) {
            Task { await model.discardUnversionedFiles() }
        }
    }

    // MARK: - Blank Area Glass Context Menu

    private var changesBlankAreaMenuContent: GlassContextMenuContent {
        var entries: [GlassMenuEntry] = []

        if isChangeListMode {
            entries.append(.action(GlassMenuAction(
                title: lang.t("新建更改列表...", "New Changelist..."),
                icon: "plus",
                tint: Color(hex: 0x4A8EF7)
            ) {
                model.moveAfterCreatePaths = []
                model.showCreateChangeListSheet = true
            }))

            entries.append(.divider())

            entries.append(.action(GlassMenuAction(
                title: lang.t("展开全部分组", "Expand All Changelists"),
                icon: "rectangle.expand.vertical",
                tint: Color(hex: 0x32B5AD)
            ) {
                withAnimation(.easeOut(duration: 0.16)) {
                    model.setAllChangeListsCollapsed(false)
                }
            }))

            entries.append(.action(GlassMenuAction(
                title: lang.t("折叠全部分组", "Collapse All Changelists"),
                icon: "rectangle.compress.vertical",
                tint: Color(hex: 0x5B6DF2)
            ) {
                withAnimation(.easeOut(duration: 0.16)) {
                    model.setAllChangeListsCollapsed(true)
                }
            }))

            entries.append(.divider())
        }

        entries.append(.action(GlassMenuAction(
            title: lang.t("刷新", "Refresh"),
            icon: "arrow.clockwise",
            tint: Color(hex: 0x39B87A)
        ) {
            Task { await model.refreshStatusAndChanges() }
        }))

        return GlassContextMenuContent(
            header: GlassMenuHeader(
                title: isChangeListMode
                    ? lang.t("变更列表", "Changelists")
                    : lang.t("工作区改动", "Working Tree"),
                badgeText: isChangeListMode
                    ? lang.t("\(model.changeListSections.count) 个分组", "\(model.changeListSections.count) list(s)")
                    : nil,
                badgeTint: GitXTheme.editor.accent,
                icon: .symbol(
                    isChangeListMode ? "list.bullet.rectangle.portrait" : "tray.2",
                    GitXTheme.editor.accent
                )
            ),
            width: 224,
            entries: entries
        )
    }

    // MARK: - Changelist Mode Card

    private func changeListCard(_ section: ChangeListSection) -> some View {
        let list = section.list
        let accent = GitXTheme.accentColor(for: list.accentIndex)
        let isDropTargeted = hoveredDropListId == list.id
        let checkState = model.checkState(for: section)
        let displayName = list.displayName(in: lang)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.toggleChangeListCollapsed(id: list.id)
                    }
                } label: {
                    Image(systemName: list.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if list.isExcludedFromCommit {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF29F3D))
                        .frame(width: 15, height: 15)
                        .help(lang.t("不提交保护已开启：此列表中的文件不会随提交带入", "Protected from commit: files in this list are excluded"))
                } else {
                    Button {
                        model.toggleChangeListCommitSelection(section)
                    } label: {
                        Image(systemName: checkSymbol(for: checkState))
                            .font(.system(size: 13))
                            .foregroundStyle(checkState == .none ? .secondary : accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(section.allActiveFiles.isEmpty)
                    .help(checkState == .all ? lang.t("取消勾选此列表", "Uncheck changelist") : lang.t("勾选此列表全部文件", "Check all files in changelist"))
                }

                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)

                Text(displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(lang.t("\(section.files.count) 个文件", "\(section.files.count) file(s)"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(accent.opacity(0.13), in: Capsule())

                if list.isActive {
                    Text(lang.t("激活", "Active"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(accent.opacity(0.32), lineWidth: 0.75)
                        }
                }

                if list.isExcludedFromCommit {
                    Text(lang.t("不提交", "Protected"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF29F3D))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color(hex: 0xF29F3D).opacity(scheme == .dark ? 0.20 : 0.12), in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color(hex: 0xF29F3D).opacity(0.35), lineWidth: 0.75)
                        }
                }

                Spacer(minLength: 4)

                GlassMenuAnchorButton(
                    alignTrailing: true,
                    helpText: lang.t("变更列表操作", "Changelist Actions"),
                    content: { changeListMenuContent(for: section) }
                ) { isHovered, isOpen in
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isOpen || isHovered ? accent : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            isOpen
                                ? accent.opacity(scheme == .dark ? 0.24 : 0.14)
                                : (isHovered ? GitXTheme.subtleFill(scheme: scheme).opacity(1.5) : GitXTheme.subtleFill(scheme: scheme)),
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .glassContextMenu {
                changeListMenuContent(for: section)
            }

            if !list.isCollapsed {
                if section.files.isEmpty {
                    let emptyText: String = {
                        if list.isExcludedFromCommit && section.rememberedCleanCount > 0 {
                            return lang.t(
                                "当前无改动，已记住 \(section.rememberedCleanCount) 个保护路径",
                                "No changes now · \(section.rememberedCleanCount) protected path(s) remembered"
                            )
                        }
                        if !model.fileFilterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !section.allActiveFiles.isEmpty {
                            return lang.t("无匹配筛选条件的文件", "No files match filter")
                        }
                        return lang.t("拖入文件以归类到此变更列表", "Drag files here to group them")
                    }()
                    Text(emptyText)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .glassContextMenu {
                            changeListMenuContent(for: section)
                        }
                } else if model.useTreeView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(section.treeRows) { row in
                            if row.isDirectory {
                                treeDirectoryRow(
                                    row,
                                    accent: accent,
                                    isProtected: list.isExcludedFromCommit,
                                    showCheckbox: true,
                                    otherLists: model.changeListState.lists.filter { $0.id != list.id },
                                    includeMoveToUnversioned: false
                                )
                            } else if let change = row.change {
                                changeListFileRow(change, in: list, indent: CGFloat(row.depth * 14))
                            }
                        }
                    }
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(section.files) { file in
                            changeListFileRow(file, in: list)
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isDropTargeted ? accent.opacity(scheme == .dark ? 0.14 : 0.08) : GitXTheme.subtleFill(scheme: scheme).opacity(0.45))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isDropTargeted ? accent : GitXTheme.cardBorder(scheme: scheme).opacity(0.65), lineWidth: isDropTargeted ? 1.6 : 0.75)
                .allowsHitTesting(false)
        }
        .dropDestination(for: String.self) { droppedPaths, _ in
            guard !droppedPaths.isEmpty else { return false }
            model.moveFiles(droppedPaths, to: list.id)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.15)) {
                if targeted {
                    hoveredDropListId = list.id
                } else if hoveredDropListId == list.id {
                    hoveredDropListId = nil
                }
            }
        }
    }

    private func changeListMenuContent(for section: ChangeListSection) -> GlassContextMenuContent {
        let list = section.list
        let accent = GitXTheme.accentColor(for: list.accentIndex)
        let otherLists = model.changeListState.lists.filter { $0.id != list.id }
        let activePaths = section.allActiveFiles.map(\.path)
        let hasFiles = !section.allActiveFiles.isEmpty

        var entries: [GlassMenuEntry] = []

        if !list.isExcludedFromCommit {
            entries.append(.action(GlassMenuAction(
                title: lang.t("只提交此分组...", "Commit This Changelist Only..."),
                icon: "checkmark.circle",
                tint: Color(hex: 0x10B981),
                isDisabled: !hasFiles
            ) {
                model.selectOnlyChangeListForCommit(section, focusComposer: true)
            }))
        }

        if hasFiles {
            entries.append(.action(GlassMenuAction(
                title: lang.t("回滚此分组改动...", "Rollback Changes..."),
                icon: "arrow.uturn.backward",
                tint: Color(hex: 0xEF4444),
                isDestructive: true
            ) {
                requestDiscardSection(section)
            }))

            var moveItems: [GlassMenuSubmenuItem] = otherLists.map { target in
                .option(GlassMenuSubmenuOption(
                    title: target.displayName(in: lang),
                    dotColor: GitXTheme.accentColor(for: target.accentIndex),
                    trailingSymbol: target.isExcludedFromCommit ? "lock.fill" : nil,
                    trailingTint: Color(hex: 0xF29F3D)
                ) {
                    model.moveFiles(activePaths, to: target.id)
                })
            }
            if !otherLists.isEmpty {
                moveItems.append(.divider())
            }
            moveItems.append(.option(GlassMenuSubmenuOption(
                title: lang.t("新建更改列表并移动...", "New Changelist and Move..."),
                icon: "plus",
                tint: Color(hex: 0x4A8EF7)
            ) {
                model.moveAfterCreatePaths = activePaths
                model.showCreateChangeListSheet = true
            }))

            entries.append(.submenu(GlassMenuSubmenu(
                title: lang.t("移动到另一个更改列表", "Move to Another Changelist"),
                icon: "arrow.right.circle",
                tint: Color(hex: 0x5B6DF2),
                items: moveItems
            )))
        }

        if !entries.isEmpty {
            entries.append(.divider())
        }

        entries.append(.action(GlassMenuAction(
            title: lang.t("新建更改列表...", "New Changelist..."),
            icon: "plus",
            tint: Color(hex: 0x4A8EF7)
        ) {
            model.moveAfterCreatePaths = []
            model.showCreateChangeListSheet = true
        }))

        if !list.isDefault {
            entries.append(.action(GlassMenuAction(
                title: lang.t("删除更改列表", "Delete Changelist"),
                icon: "trash",
                tint: Color(hex: 0xEF4444),
                isDestructive: true
            ) {
                model.deleteChangeList(id: list.id)
            }))
        }

        if !list.isActive {
            entries.append(.action(GlassMenuAction(
                title: lang.t("设为活动更改列表", "Set Active Changelist"),
                icon: "bolt.circle",
                tint: Color(hex: 0xF29F3D)
            ) {
                model.setActiveChangeList(id: list.id)
            }))
        }

        entries.append(.action(GlassMenuAction(
            title: lang.t("编辑更改列表...", "Edit Changelist..."),
            icon: "pencil",
            tint: accent
        ) {
            model.editingChangeList = list
        }))

        entries.append(.action(GlassMenuAction(
            title: list.isExcludedFromCommit
                ? lang.t("关闭不提交保护", "Disable Commit Protection")
                : lang.t("开启不提交保护", "Protect from Commit"),
            icon: list.isExcludedFromCommit ? "lock.open" : "lock",
            tint: Color(hex: 0xF29F3D)
        ) {
            model.toggleChangeListProtection(id: list.id)
        }))

        if list.isExcludedFromCommit && section.rememberedCleanCount > 0 {
            entries.append(.action(GlassMenuAction(
                title: lang.t("清理 \(section.rememberedCleanCount) 个已还原路径", "Clear \(section.rememberedCleanCount) Clean Path(s)"),
                icon: "sparkles",
                tint: Color(hex: 0x8A63F2)
            ) {
                model.pruneRememberedPaths(for: list.id)
            }))
        }

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("从本地更改创建补丁...", "Create Patch from Local Changes..."),
            icon: "doc.badge.plus",
            tint: Color(hex: 0x8A63F2),
            isDisabled: !hasFiles
        ) {
            Task {
                await model.exportPatch(
                    for: section.allActiveFiles,
                    defaultName: list.displayName(in: lang)
                )
            }
        }))

        entries.append(.action(GlassMenuAction(
            title: lang.t("作为补丁复制到剪贴板", "Copy as Patch to Clipboard"),
            icon: "doc.on.doc",
            tint: Color(hex: 0x8A63F2),
            isDisabled: !hasFiles
        ) {
            Task {
                await model.copyPatchToClipboard(for: section.allActiveFiles)
            }
        }))

        entries.append(.action(GlassMenuAction(
            title: lang.t("搁置 / 贮藏更改", "Shelve / Stash Changes"),
            icon: "archivebox",
            tint: Color(hex: 0x32B5AD),
            isDisabled: !hasFiles
        ) {
            Task { await model.stashChangeList(section) }
        }))

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("刷新", "Refresh"),
            icon: "arrow.clockwise",
            tint: Color(hex: 0x39B87A)
        ) {
            Task { await model.refreshStatusAndChanges() }
        }))

        return GlassContextMenuContent(
            header: GlassMenuHeader(
                title: list.displayName(in: lang),
                badgeText: lang.t("\(section.allActiveFiles.count) 个文件", "\(section.allActiveFiles.count) file(s)"),
                badgeTint: accent,
                icon: .dot(accent)
            ),
            width: 262,
            entries: entries
        )
    }

    private func changeListFileRow(_ file: GitFileChange, in list: ChangeList, indent: CGFloat = 0) -> some View {
        let isSelected = model.selectedFile?.path == file.path
        let kind: GitChangeKind = {
            if file.isConflicted { return .unmerged }
            if file.isUntracked { return .untracked }
            return file.indexKind ?? file.workTreeKind ?? .modified
        }()
        let isChecked = !list.isExcludedFromCommit && model.selectedCommitPaths.contains(file.path)
        let listAccent = GitXTheme.accentColor(for: list.accentIndex)
        let otherLists = model.changeListState.lists.filter { $0.id != list.id }

        return ChangeListFileRowView(
            file: file,
            kind: kind,
            kindColor: GitXTheme.changeKindColor(kind, scheme: scheme),
            isChecked: isChecked,
            isProtected: list.isExcludedFromCommit,
            checkTint: listAccent,
            isSelected: isSelected,
            accentColor: GitXTheme.editor.accent,
            showDirectory: !file.directoryPath.isEmpty && !model.useTreeView,
            indent: indent,
            otherLists: otherLists,
            onToggleCheck: {
                model.toggleFileCommitSelection(file.path, in: list)
            },
            onCommitOnlyThisFile: {
                model.selectOnlyFilesForCommit([file.path], focusComposer: true)
            },
            onDiscard: {
                requestDiscardFile(file)
            },
            onSelect: {
                model.selectFile(file, staged: false)
            },
            onCopyPath: {
                model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
            },
            onOpenSource: {
                model.openSourceFile(file)
            },
            onRevealInFinder: {
                model.revealSourceFileInFinder(file)
            },
            onCreatePatch: {
                Task { await model.exportPatch(for: [file], defaultName: file.fileName) }
            },
            onCopyPatch: {
                Task { await model.copyPatchToClipboard(for: [file]) }
            },
            onMoveToList: { targetId in
                model.moveFiles([file.path], to: targetId)
            },
            onMoveToNewList: {
                model.moveAfterCreatePaths = [file.path]
                model.showCreateChangeListSheet = true
            },
            onMoveToUnversioned: file.isUntracked ? {
                model.moveFilesToUnversioned([file.path])
            } : nil,
            onShowHistory: file.isUntracked ? nil : {
                model.openFileHistory(path: file.path)
            },
            onShowBlame: file.isUntracked ? nil : {
                model.openFileBlame(path: file.path)
            }
        )
        .draggable(file.path)
    }

    private var unversionedFilesCard: some View {
        let accent = GitXTheme.changeKindColor(.untracked, scheme: scheme)
        let checkState = model.unversionedCheckState()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.isUnversionedCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: model.isUnversionedCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    model.toggleUnversionedSelection()
                } label: {
                    Image(systemName: checkSymbol(for: checkState))
                        .font(.system(size: 13))
                        .foregroundStyle(checkState == .none ? .secondary : accent)
                }
                .buttonStyle(.plain)
                .disabled(model.allUnversionedFiles.isEmpty)
                .help(checkState == .all ? lang.t("取消勾选全部新增文件", "Uncheck all unversioned files") : lang.t("勾选全部新增文件", "Check all unversioned files"))

                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)

                Text(lang.t("新增 / 未跟踪", "New / Unversioned"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)

                Text(lang.t("\(model.unversionedFiles.count) 个文件", "\(model.unversionedFiles.count) file(s)"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(accent.opacity(0.13), in: Capsule())

                Spacer(minLength: 4)

                GlassMenuAnchorButton(
                    alignTrailing: true,
                    helpText: lang.t("新增 / 未跟踪文件操作", "New / Unversioned Files Actions"),
                    content: { unversionedMenuContent }
                ) { isHovered, isOpen in
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isOpen || isHovered ? accent : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            isOpen
                                ? accent.opacity(scheme == .dark ? 0.24 : 0.14)
                                : (isHovered ? GitXTheme.subtleFill(scheme: scheme).opacity(1.5) : GitXTheme.subtleFill(scheme: scheme)),
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .glassContextMenu {
                unversionedMenuContent
            }

            if !model.isUnversionedCollapsed {
                if model.unversionedFiles.isEmpty {
                    Text(model.allUnversionedFiles.isEmpty
                         ? lang.t("可将未跟踪文件拖回此处", "Drop untracked files here")
                         : lang.t("无匹配筛选条件的文件", "No files match filter"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                } else if model.useTreeView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.unversionedTreeRows) { row in
                            if row.isDirectory {
                                treeDirectoryRow(
                                    row,
                                    accent: accent,
                                    isProtected: false,
                                    showCheckbox: true,
                                    otherLists: model.changeListState.lists.filter { !$0.isDefault },
                                    includeMoveToUnversioned: false
                                )
                            } else if let change = row.change {
                                unversionedFileRow(change, indent: CGFloat(row.depth * 14))
                            }
                        }
                    }
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(model.unversionedFiles) { file in
                            unversionedFileRow(file)
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(hoveredDropUnversioned ? accent.opacity(scheme == .dark ? 0.14 : 0.08) : GitXTheme.subtleFill(scheme: scheme).opacity(0.45))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(hoveredDropUnversioned ? accent : GitXTheme.cardBorder(scheme: scheme).opacity(0.65), lineWidth: hoveredDropUnversioned ? 1.6 : 0.75)
                .allowsHitTesting(false)
        }
        .dropDestination(for: String.self) { droppedPaths, _ in
            let untrackedSet = Set(model.changes.filter(\.isUntracked).map(\.path))
            let validPaths = droppedPaths.filter { untrackedSet.contains($0) }
            guard !validPaths.isEmpty else { return false }
            model.moveFilesToUnversioned(validPaths)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.15)) {
                hoveredDropUnversioned = targeted
            }
        }
    }

    private var unversionedMenuContent: GlassContextMenuContent {
        let paths = model.allUnversionedFiles.map(\.path)
        let hasFiles = !paths.isEmpty
        let customLists = model.changeListState.lists.filter { !$0.isDefault }
        let accent = GitXTheme.changeKindColor(.untracked, scheme: scheme)

        var entries: [GlassMenuEntry] = [
            .action(GlassMenuAction(
                title: lang.t("只提交这些新增文件...", "Commit Only Unversioned Files..."),
                icon: "checkmark.circle",
                tint: Color(hex: 0x10B981),
                isDisabled: !hasFiles
            ) {
                model.selectOnlyFilesForCommit(paths, focusComposer: true)
            }),
            .action(GlassMenuAction(
                title: lang.t("全部加入版本控制 (git add)", "Add All to Version Control (git add)"),
                icon: "plus.circle",
                tint: Color(hex: 0x39B87A),
                isDisabled: !hasFiles
            ) {
                Task { await model.stageUnversionedFiles() }
            })
        ]

        if hasFiles {
            var moveItems: [GlassMenuSubmenuItem] = customLists.map { target in
                .option(GlassMenuSubmenuOption(
                    title: target.displayName(in: lang),
                    dotColor: GitXTheme.accentColor(for: target.accentIndex),
                    trailingSymbol: target.isExcludedFromCommit ? "lock.fill" : nil,
                    trailingTint: Color(hex: 0xF29F3D)
                ) {
                    model.moveFiles(paths, to: target.id)
                })
            }
            if !customLists.isEmpty {
                moveItems.append(.divider())
            }
            moveItems.append(.option(GlassMenuSubmenuOption(
                title: lang.t("新建更改列表并移动...", "New Changelist and Move..."),
                icon: "plus",
                tint: Color(hex: 0x4A8EF7)
            ) {
                model.moveAfterCreatePaths = paths
                model.showCreateChangeListSheet = true
            }))

            entries.append(.submenu(GlassMenuSubmenu(
                title: lang.t("移动到更改列表", "Move Files to Changelist"),
                icon: "arrow.right.circle",
                tint: Color(hex: 0x5B6DF2),
                items: moveItems
            )))
        }

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("新建更改列表...", "New Changelist..."),
            icon: "plus",
            tint: Color(hex: 0x4A8EF7)
        ) {
            model.moveAfterCreatePaths = []
            model.showCreateChangeListSheet = true
        }))

        entries.append(.action(GlassMenuAction(
            title: lang.t("从本地更改创建补丁...", "Create Patch from Local Changes..."),
            icon: "doc.badge.plus",
            tint: Color(hex: 0x8A63F2),
            isDisabled: !hasFiles
        ) {
            Task {
                await model.exportPatch(
                    for: model.allUnversionedFiles,
                    defaultName: "unversioned-files"
                )
            }
        }))

        entries.append(.action(GlassMenuAction(
            title: lang.t("作为补丁复制到剪贴板", "Copy as Patch to Clipboard"),
            icon: "doc.on.doc",
            tint: Color(hex: 0x8A63F2),
            isDisabled: !hasFiles
        ) {
            Task { await model.copyPatchToClipboard(for: model.allUnversionedFiles) }
        }))

        entries.append(.action(GlassMenuAction(
            title: lang.t("搁置 / 贮藏这些新增文件", "Shelve / Stash Unversioned Files"),
            icon: "archivebox",
            tint: Color(hex: 0x32B5AD),
            isDisabled: !hasFiles
        ) {
            Task { await model.stashUnversionedFiles() }
        }))

        if hasFiles {
            entries.append(.divider())
            entries.append(.action(GlassMenuAction(
                title: lang.t("全部移至废纸篓...", "Move All to Trash..."),
                icon: "trash",
                tint: Color(hex: 0xEF4444),
                isDestructive: true
            ) {
                requestDiscardUnversioned()
            }))
        }

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("刷新", "Refresh"),
            icon: "arrow.clockwise",
            tint: Color(hex: 0x39B87A)
        ) {
            Task { await model.refreshStatusAndChanges() }
        }))

        return GlassContextMenuContent(
            header: GlassMenuHeader(
                title: lang.t("新增 / 未跟踪", "New / Unversioned"),
                badgeText: lang.t("\(model.allUnversionedFiles.count) 个文件", "\(model.allUnversionedFiles.count) file(s)"),
                badgeTint: accent,
                icon: .dot(accent)
            ),
            width: 262,
            entries: entries
        )
    }

    private func unversionedFileRow(_ file: GitFileChange, indent: CGFloat = 0) -> some View {
        let isSelected = model.selectedFile?.path == file.path
        let isChecked = model.selectedCommitPaths.contains(file.path)
        let accent = GitXTheme.changeKindColor(.untracked, scheme: scheme)

        return ChangeListFileRowView(
            file: file,
            kind: .untracked,
            kindColor: accent,
            isChecked: isChecked,
            isProtected: false,
            checkTint: accent,
            isSelected: isSelected,
            accentColor: GitXTheme.editor.accent,
            showDirectory: !file.directoryPath.isEmpty && !model.useTreeView,
            indent: indent,
            otherLists: model.changeListState.lists.filter { !$0.isDefault },
            onToggleCheck: {
                model.toggleUnversionedFileSelection(file.path)
            },
            onCommitOnlyThisFile: {
                model.selectOnlyFilesForCommit([file.path], focusComposer: true)
            },
            onDiscard: {
                requestDiscardFile(file)
            },
            onSelect: {
                model.selectFile(file, staged: false)
            },
            onCopyPath: {
                model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
            },
            onOpenSource: {
                model.openSourceFile(file)
            },
            onRevealInFinder: {
                model.revealSourceFileInFinder(file)
            },
            onCreatePatch: {
                Task { await model.exportPatch(for: [file], defaultName: file.fileName) }
            },
            onCopyPatch: {
                Task { await model.copyPatchToClipboard(for: [file]) }
            },
            onMoveToList: { targetId in
                model.moveFiles([file.path], to: targetId)
            },
            onMoveToNewList: {
                model.moveAfterCreatePaths = [file.path]
                model.showCreateChangeListSheet = true
            },
            onMoveToUnversioned: nil,
            onStageIntoChanges: {
                Task { await model.stageFile(file) }
            }
        )
        .draggable(file.path)
    }

    private func treeDirectoryRow(
        _ row: FlatFileTreeRow,
        accent: Color,
        isProtected: Bool,
        showCheckbox: Bool,
        otherLists: [ChangeList],
        includeMoveToUnversioned: Bool
    ) -> some View {
        let dirCheckState = model.checkState(forFilePaths: row.descendantFilePaths, isProtected: isProtected)
        return HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    model.toggleTreeDirectoryCollapsed(row.collapseKey)
                }
            } label: {
                Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showCheckbox {
                if isProtected {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(hex: 0xF29F3D).opacity(0.85))
                        .frame(width: 14, height: 14)
                } else {
                    Button {
                        model.toggleFilesCommitSelection(row.descendantFilePaths, isProtected: isProtected)
                    } label: {
                        Image(systemName: checkSymbol(for: dirCheckState))
                            .font(.system(size: 13))
                            .foregroundStyle(dirCheckState == .none ? .secondary : accent)
                    }
                    .buttonStyle(.plain)
                    .help(dirCheckState == .all ? lang.t("取消勾选此目录", "Uncheck directory") : lang.t("勾选此目录下全部文件", "Check all files in directory"))
                }
            }

            Image(systemName: "folder.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(accent.opacity(0.85))

            Text(row.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isProtected ? .secondary : .primary)
                .lineLimit(1)

            Text("\(row.descendantFilePaths.count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth * 14 + 4))
        .padding(.trailing, 6)
        .padding(.vertical, 3.5)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.14)) {
                model.toggleTreeDirectoryCollapsed(row.collapseKey)
            }
        }
        .glassContextMenu {
            var entries: [GlassMenuEntry] = []

            if showCheckbox && !isProtected {
                entries.append(.action(GlassMenuAction(
                    title: dirCheckState == .all
                        ? lang.t("取消勾选此目录", "Uncheck Directory")
                        : lang.t("勾选此目录下全部文件", "Check Directory"),
                    icon: dirCheckState == .all ? "minus.square" : "checkmark.square",
                    tint: accent
                ) {
                    model.toggleFilesCommitSelection(row.descendantFilePaths, isProtected: isProtected)
                }))
            }

            if isChangeListMode {
                var moveItems: [GlassMenuSubmenuItem] = otherLists.map { target in
                    .option(GlassMenuSubmenuOption(
                        title: target.displayName(in: lang),
                        dotColor: GitXTheme.accentColor(for: target.accentIndex),
                        trailingSymbol: target.isExcludedFromCommit ? "lock.fill" : nil,
                        trailingTint: Color(hex: 0xF29F3D)
                    ) {
                        model.moveFiles(row.descendantFilePaths, to: target.id)
                    })
                }
                if includeMoveToUnversioned {
                    if !moveItems.isEmpty {
                        moveItems.append(.divider())
                    }
                    moveItems.append(.option(GlassMenuSubmenuOption(
                        title: lang.t("移回新增 / 未跟踪", "Move Back to New / Unversioned"),
                        icon: "arrow.uturn.down.circle",
                        tint: Color(hex: 0x10B981)
                    ) {
                        model.moveFilesToUnversioned(row.descendantFilePaths)
                    }))
                }
                if !otherLists.isEmpty {
                    moveItems.append(.divider())
                }
                moveItems.append(.option(GlassMenuSubmenuOption(
                    title: lang.t("新建更改列表并移动...", "New Changelist and Move..."),
                    icon: "plus",
                    tint: Color(hex: 0x4A8EF7)
                ) {
                    model.moveAfterCreatePaths = row.descendantFilePaths
                    model.showCreateChangeListSheet = true
                }))

                entries.append(.submenu(GlassMenuSubmenu(
                    title: lang.t("移动目录内文件到", "Move Directory Files to"),
                    icon: "arrow.right.circle",
                    tint: Color(hex: 0x5B6DF2),
                    countBadge: "\(row.descendantFilePaths.count)",
                    items: moveItems
                )))
            }

            return GlassContextMenuContent(
                header: GlassMenuHeader(
                    title: row.name,
                    badgeText: lang.t("\(row.descendantFilePaths.count) 个文件", "\(row.descendantFilePaths.count)"),
                    badgeTint: accent,
                    icon: .symbol("folder.fill", accent)
                ),
                width: 248,
                entries: entries
            )
        }
    }

    private func checkSymbol(for state: ChangeListCheckState) -> String {
        switch state {
        case .all: return "checkmark.square.fill"
        case .partial: return "minus.square.fill"
        case .none: return "square"
        }
    }

    // MARK: - Staging Mode Card

    private func fileSection(
        title: String,
        files: [GitFileChange],
        treeRows: [FlatFileTreeRow],
        staged: Bool,
        accent: Color,
        bulkTitle: String,
        bulkAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 5) {
                    Circle().fill(accent).frame(width: 7, height: 7)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("\(files.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                Spacer()
                if !files.isEmpty {
                    Button(bulkTitle, action: bulkAction)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(accent.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)

            if files.isEmpty {
                Text(staged ? lang.t("暂无已暂存文件", "No staged files") : lang.t("没有未暂存改动", "No unstaged changes"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else if model.useTreeView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(treeRows) { row in
                        if row.isDirectory {
                            treeDirectoryRow(
                                row,
                                accent: accent,
                                isProtected: false,
                                showCheckbox: false,
                                otherLists: [],
                                includeMoveToUnversioned: false
                            )
                        } else if let change = row.change {
                            fileRow(change, staged: staged, indent: CGFloat(row.depth * 14))
                        }
                    }
                }
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(files) { file in
                        fileRow(file, staged: staged)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(GitXTheme.subtleFill(scheme: scheme).opacity(0.45))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(GitXTheme.cardBorder(scheme: scheme).opacity(0.65), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    private func fileRow(_ file: GitFileChange, staged: Bool, indent: CGFloat = 0) -> some View {
        let isSelected = model.selectedFile?.path == file.path && model.selectedFileIsStaged == staged
        let kind = file.displayKind(forStaged: staged)

        return ChangeFileRowView(
            file: file,
            kind: kind,
            kindColor: badgeColor(for: kind),
            staged: staged,
            isSelected: isSelected,
            accentColor: GitXTheme.editor.accent,
            showDirectory: !file.directoryPath.isEmpty && !model.useTreeView,
            indent: indent,
            onToggleStage: {
                Task {
                    if staged {
                        await model.unstageFile(file)
                    } else {
                        await model.stageFile(file)
                    }
                }
            },
            onDiscard: {
                requestDiscardFile(file)
            },
            onSelect: {
                model.selectFile(file, staged: staged)
            },
            onCopyPath: {
                model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
            },
            onShowHistory: file.isUntracked ? nil : {
                model.openFileHistory(path: file.path)
            },
            onShowBlame: file.isUntracked ? nil : {
                model.openFileBlame(path: file.path)
            }
        )
    }

    private func badgeColor(for kind: GitChangeKind) -> Color {
        GitXTheme.changeKindColor(kind, scheme: scheme)
    }
}

private struct CommitComposerView: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @FocusState private var isSummaryFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(lang.t("提交说明", "Commit Message"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if model.changesViewMode == .changelists {
                    let count = model.selectedFilesForChangeListCommit.count
                    let targetList = model.selectedCommitChangeList
                    let accent = targetList.map { GitXTheme.accentColor(for: $0.accentIndex) }
                        ?? GitXTheme.editor.accent
                    let badgeText: String = {
                        if let targetList {
                            return lang.t("\(targetList.displayName(in: lang)) · \(count) 个文件", "\(targetList.displayName(in: lang)) · \(count)")
                        }
                        return lang.t("已选 \(count) 个文件", "\(count) selected")
                    }()
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(count > 0 ? accent : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            (count > 0 ? accent : GitXTheme.editor.secondary).opacity(scheme == .dark ? 0.18 : 0.11),
                            in: Capsule()
                        )
                }
                Spacer()
                Button {
                    model.clearCommitMessage()
                    isSummaryFocused = true
                } label: {
                    Label(lang.t("清空", "Clear"), systemImage: "xmark.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.isGeneratingAI || model.isBusy || (model.commitSummary.isEmpty && model.commitBody.isEmpty))
                .help(lang.t("清空提交标题和正文", "Clear commit summary and body"))
                Button {
                    Task { await model.generateCommitMessageWithAI() }
                } label: {
                    HStack(spacing: 4) {
                        if model.isGeneratingAI {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(model.isGeneratingAI ? lang.t("生成中...", "Generating...") : lang.t("AI 生成", "AI Generate"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x8A63F2))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color(hex: 0x8A63F2).opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.isGeneratingAI)
                .help(
                    store.settings.aiConfig.isEnabled
                        ? (model.changesViewMode == .changelists
                            ? lang.t("根据已勾选文件的 Diff 生成提交信息", "Generate commit message from checked files' diff")
                            : lang.t("根据已暂存 Diff 生成提交信息", "Generate commit message from staged diff"))
                        : lang.t("请先在设置中启用 AI 助手", "Enable AI Assistant in Settings first")
                )
            }

            if model.operationInProgress != nil && model.changesViewMode == .changelists {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(hex: 0xF59E0B))
                    Text(lang.t("合并中请使用顶部按钮或切换至暂存区提交", "Use the top banner or switch to Staging to commit"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(lang.t("切到暂存区", "Staging")) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            model.setChangesViewMode(.staging)
                        }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x3B82F6))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color(hex: 0x3B82F6).opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(hex: 0xF59E0B).opacity(scheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            TextField(lang.t("摘要（如 feat(ui): 优化仓库卡片状态）", "Summary (e.g. feat(ui): refine repo card status)"), text: $model.commitSummary)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .focused($isSummaryFocused)
                .padding(.horizontal, 11)
                .padding(.vertical, 8.5)
                .glassFieldSurface()
                .onSubmit {
                    if model.canCommit {
                        Task { await model.submitCommit() }
                    }
                }
                .onChange(of: model.commitComposerFocusToken) { _, _ in
                    isSummaryFocused = true
                }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.commitBody)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(height: 76)
                    .padding(6)

                if model.commitBody.isEmpty {
                    Text(lang.t("详细描述（可选）", "Extended description (optional)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .glassFieldSurface()

            HStack(spacing: 8) {
                GlassCompactCheckboxToggle(
                    title: "Amend",
                    isOn: Binding(
                        get: { model.isAmend },
                        set: { val in Task { await model.toggleAmend(val) } }
                    ),
                    tint: GitXTheme.editor.accent
                )

                GlassCompactCheckboxToggle(
                    title: lang.t("提交后推送", "Push after commit"),
                    isOn: $model.pushAfterCommit,
                    tint: GitXTheme.editor.accent
                )

                Spacer()

                Button {
                    Task { await model.submitCommit() }
                } label: {
                    Text(model.isAmend ? lang.t("修补提交", "Amend") : (model.pushAfterCommit ? lang.t("提交并推送", "Commit & Push") : lang.t("提交", "Commit")))
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .regular))
                .disabled(!model.canCommit)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .glassCard(cornerRadius: 16, padding: 13)
    }
}

private struct ChangeFileRowView: View {
    let file: GitFileChange
    let kind: GitChangeKind
    let kindColor: Color
    let staged: Bool
    let isSelected: Bool
    let accentColor: Color
    let showDirectory: Bool
    let indent: CGFloat
    let onToggleStage: () -> Void
    let onDiscard: () -> Void
    let onSelect: () -> Void
    let onCopyPath: () -> Void
    var onShowHistory: (() -> Void)? = nil
    var onShowBlame: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleStage) {
                Image(systemName: staged ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5))
                    .foregroundStyle(staged ? Color(hex: 0x10B981) : .secondary)
            }
            .buttonStyle(.plain)
            .help(staged ? lang.t("取消暂存", "Unstage") : lang.t("暂存文件", "Stage File"))

            Text(kind.label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(kindColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))

            HStack(spacing: 6) {
                Text(file.fileName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(GitXTheme.changeFileNameColor(kind, scheme: scheme))
                    .strikethrough(kind == .deleted)
                    .lineLimit(1)
                    .layoutPriority(1)
                if showDirectory {
                    Text(file.directoryPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if !staged {
                Button(action: onDiscard) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                        .frame(width: 24, height: 24)
                        .background(isHovered ? GitXTheme.subtleFill(scheme: scheme) : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                .help(file.isUntracked ? lang.t("移到废纸篓", "Move to Trash") : lang.t("丢弃改动", "Discard Changes"))
            }
        }
        .padding(.leading, indent + 6)
        .padding(.trailing, 6)
        .padding(.vertical, 6.5)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accentColor.opacity(0.15))
            } else if isHovered {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(GitXTheme.subtleFill(scheme: scheme))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .glassContextMenu {
            var entries: [GlassMenuEntry] = [
                .action(GlassMenuAction(
                    title: staged ? lang.t("取消暂存", "Unstage") : lang.t("暂存文件", "Stage File"),
                    icon: staged ? "minus.circle" : "plus.circle",
                    tint: staged ? Color(hex: 0xF29F3D) : Color(hex: 0x10B981),
                    action: onToggleStage
                ))
            ]
            if !staged {
                entries.append(.action(GlassMenuAction(
                    title: file.isUntracked ? lang.t("移到废纸篓...", "Move to Trash...") : lang.t("丢弃改动...", "Discard Changes..."),
                    icon: file.isUntracked ? "trash" : "arrow.uturn.backward",
                    tint: Color(hex: 0xEF4444),
                    isDestructive: true,
                    action: onDiscard
                )))
            }
            entries.append(.divider())
            if let onShowHistory {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("查看文件历史", "View File History"),
                    icon: "clock.arrow.circlepath",
                    tint: Color(hex: 0x4A8EF7),
                    action: onShowHistory
                )))
            }
            if let onShowBlame {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("查看逐行追溯 (Blame)", "View Blame"),
                    icon: "text.alignleft",
                    tint: Color(hex: 0x8B5CF6),
                    action: onShowBlame
                )))
            }
            if onShowHistory != nil || onShowBlame != nil {
                entries.append(.divider())
            }
            entries.append(.action(GlassMenuAction(
                title: lang.t("复制相对路径", "Copy Relative Path"),
                icon: "link",
                tint: Color(hex: 0x4A8EF7),
                action: onCopyPath
            )))

            return GlassContextMenuContent(
                header: GlassMenuHeader(
                    title: file.fileName,
                    subtitle: file.directoryPath.isEmpty ? nil : file.directoryPath,
                    icon: .badge(kind.label, kindColor)
                ),
                width: 236,
                entries: entries
            )
        }
    }
}

private struct ChangeListFileRowView: View {
    @Environment(AppStore.self) private var store
    let file: GitFileChange
    let kind: GitChangeKind
    let kindColor: Color
    let isChecked: Bool
    let isProtected: Bool
    let checkTint: Color
    let isSelected: Bool
    let accentColor: Color
    let showDirectory: Bool
    let indent: CGFloat
    let otherLists: [ChangeList]
    let onToggleCheck: () -> Void
    let onCommitOnlyThisFile: () -> Void
    let onDiscard: () -> Void
    let onSelect: () -> Void
    let onCopyPath: () -> Void
    let onOpenSource: () -> Void
    let onRevealInFinder: () -> Void
    let onCreatePatch: () -> Void
    let onCopyPatch: () -> Void
    let onMoveToList: (UUID) -> Void
    let onMoveToNewList: () -> Void
    var onMoveToUnversioned: (() -> Void)? = nil
    var onStageIntoChanges: (() -> Void)? = nil
    var onShowHistory: (() -> Void)? = nil
    var onShowBlame: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            if isProtected {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0xF29F3D).opacity(0.85))
                    .frame(width: 14, height: 14)
                    .help(lang.t("受保护文件，不会随提交带入", "Protected file; excluded from commits"))
            } else {
                Button(action: onToggleCheck) {
                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13.5))
                        .foregroundStyle(isChecked ? checkTint : .secondary)
                }
                .buttonStyle(.plain)
                .help(isChecked ? lang.t("取消勾选提交", "Exclude from commit") : lang.t("勾选加入提交", "Include in commit"))
            }

            Text(kind.label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(kindColor, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))

            HStack(spacing: 6) {
                Text(file.fileName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(GitXTheme.changeFileNameColor(kind, scheme: scheme, isProtected: isProtected))
                    .strikethrough(kind == .deleted)
                    .lineLimit(1)
                    .layoutPriority(1)
                if showDirectory {
                    Text(file.directoryPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            Button(action: onDiscard) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background(isHovered ? GitXTheme.subtleFill(scheme: scheme) : Color.clear, in: Circle())
            }
            .buttonStyle(.plain)
            .help(file.isUntracked ? lang.t("移到废纸篓", "Move to Trash") : lang.t("丢弃改动", "Discard Changes"))
        }
        .padding(.leading, indent + 6)
        .padding(.trailing, 6)
        .padding(.vertical, 6.5)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accentColor.opacity(0.15))
            } else if isHovered {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(GitXTheme.subtleFill(scheme: scheme))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .glassContextMenu {
            fileContextMenuContent
        }
    }

    private var fileContextMenuContent: GlassContextMenuContent {
        var entries: [GlassMenuEntry] = []

        if !isProtected {
            entries.append(.action(GlassMenuAction(
                title: lang.t("只提交此文件...", "Commit This File Only..."),
                icon: "checkmark.circle",
                tint: Color(hex: 0x10B981),
                action: onCommitOnlyThisFile
            )))
            entries.append(.action(GlassMenuAction(
                title: isChecked ? lang.t("取消勾选提交", "Exclude from Commit") : lang.t("勾选加入提交", "Include in Commit"),
                icon: isChecked ? "minus.square" : "checkmark.square",
                tint: checkTint,
                action: onToggleCheck
            )))
        }

        entries.append(.action(GlassMenuAction(
            title: file.isUntracked ? lang.t("移到废纸篓...", "Move to Trash...") : lang.t("回滚改动...", "Rollback Changes..."),
            icon: file.isUntracked ? "trash" : "arrow.uturn.backward",
            tint: Color(hex: 0xEF4444),
            isDestructive: true,
            action: onDiscard
        )))

        entries.append(.divider())

        var moveItems: [GlassMenuSubmenuItem] = otherLists.map { target in
            .option(GlassMenuSubmenuOption(
                title: target.displayName(in: lang),
                dotColor: GitXTheme.accentColor(for: target.accentIndex),
                trailingSymbol: target.isExcludedFromCommit ? "lock.fill" : nil,
                trailingTint: Color(hex: 0xF29F3D)
            ) {
                onMoveToList(target.id)
            })
        }
        if let onMoveToUnversioned {
            if !moveItems.isEmpty {
                moveItems.append(.divider())
            }
            moveItems.append(.option(GlassMenuSubmenuOption(
                title: lang.t("移回新增 / 未跟踪", "Move Back to New / Unversioned"),
                icon: "arrow.uturn.down.circle",
                tint: Color(hex: 0x10B981),
                action: onMoveToUnversioned
            )))
        }
        if !otherLists.isEmpty {
            moveItems.append(.divider())
        }
        moveItems.append(.option(GlassMenuSubmenuOption(
            title: lang.t("新建更改列表并移动...", "New Changelist and Move..."),
            icon: "plus",
            tint: Color(hex: 0x4A8EF7),
            action: onMoveToNewList
        )))

        entries.append(.submenu(GlassMenuSubmenu(
            title: lang.t("移动到另一个更改列表", "Move to Another Changelist"),
            icon: "arrow.right.circle",
            tint: Color(hex: 0x5B6DF2),
            items: moveItems
        )))

        entries.append(.action(GlassMenuAction(
            title: lang.t("新建更改列表...", "New Changelist..."),
            icon: "plus",
            tint: Color(hex: 0x4A8EF7),
            action: onMoveToNewList
        )))

        if let onStageIntoChanges {
            entries.append(.action(GlassMenuAction(
                title: lang.t("添加到版本控制 (git add)", "Add to Version Control (git add)"),
                icon: "plus.circle",
                tint: Color(hex: 0x39B87A),
                action: onStageIntoChanges
            )))
        }

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("打开源文件", "Open Source File"),
            icon: "arrow.up.forward.app",
            tint: Color(hex: 0x4A8EF7),
            action: onOpenSource
        )))

        entries.append(.action(GlassMenuAction(
            title: store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程文件","Open Remote File"),
            icon: "folder",
            tint: Color(hex: 0x32B5AD),
            action: onRevealInFinder
        )))

        if onShowHistory != nil || onShowBlame != nil {
            entries.append(.divider())
            if let onShowHistory {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("查看文件历史", "View File History"),
                    icon: "clock.arrow.circlepath",
                    tint: Color(hex: 0x4A8EF7),
                    action: onShowHistory
                )))
            }
            if let onShowBlame {
                entries.append(.action(GlassMenuAction(
                    title: lang.t("查看逐行追溯 (Blame)", "View Blame"),
                    icon: "text.alignleft",
                    tint: Color(hex: 0x8B5CF6),
                    action: onShowBlame
                )))
            }
        }

        entries.append(.divider())

        entries.append(.action(GlassMenuAction(
            title: lang.t("从本地更改创建补丁...", "Create Patch from Local Changes..."),
            icon: "doc.badge.plus",
            tint: Color(hex: 0x8A63F2),
            action: onCreatePatch
        )))

        entries.append(.action(GlassMenuAction(
            title: lang.t("作为补丁复制到剪贴板", "Copy as Patch to Clipboard"),
            icon: "doc.on.doc",
            tint: Color(hex: 0x8A63F2),
            action: onCopyPatch
        )))

        entries.append(.action(GlassMenuAction(
            title: lang.t("复制相对路径", "Copy Relative Path"),
            icon: "link",
            tint: Color(hex: 0x6B7280),
            action: onCopyPath
        )))

        return GlassContextMenuContent(
            header: GlassMenuHeader(
                title: file.fileName,
                subtitle: file.directoryPath.isEmpty ? nil : file.directoryPath,
                icon: .badge(kind.label, kindColor)
            ),
            width: 264,
            entries: entries
        )
    }
}

private struct GlassCompactCheckboxToggle: View {
    let title: String
    @Binding var isOn: Bool
    var tint: Color

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 5.5) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn ? tint : (isHovered ? GitXTheme.editor.foreground.opacity(0.75) : GitXTheme.editor.secondary))
                Text(title)
                    .font(.system(size: 11.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? GitXTheme.editor.foreground : GitXTheme.editor.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4.5)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isOn
                            ? tint.opacity(scheme == .dark ? 0.16 : 0.10)
                            : (isHovered ? GitXTheme.subtleFill(scheme: scheme) : Color.clear)
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isOn ? tint.opacity(0.30) : Color.clear,
                        lineWidth: 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
