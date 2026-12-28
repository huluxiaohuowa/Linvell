import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var sidebarSearch = ""
    @State private var showAddPopover = false

    // Drag & Drop state (hover state is isolated per row view to avoid full sidebar re-renders)
    @State private var draggingRepoId: UUID?
    @State private var dropVersionByRepo: [UUID: Int] = [:]
    @State private var dropTargetGroupId: UUID?
    @State private var dropTargetUngrouped = false
    @State private var dropTargetPinned = false
    @State private var dropTargetRepoId: UUID?
    @State private var expandedWorktreeParentIds: Set<UUID> = []
    @State private var sidebarRemoveTarget: SidebarRemoveWorktreeTarget?

    var body: some View {
        VStack(spacing: 0) {
            Text(lang.t("源代码管理", "SOURCE CONTROL"))
                .font(.system(size:11,weight:.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.horizontal,14)
                .frame(height:36)

            // Elevated Search Capsule with embedded ⌘K
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(lang.t("过滤仓库...", "Filter repositories..."), text: $sidebarSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !sidebarSearch.isEmpty {
                    Button {
                        sidebarSearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            session.showQuickSwitcher = true
                        }
                    } label: {
                        Text("⌘K")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(lang.t("快速切换仓库 (⌘K)", "Quick Switch Repository (⌘K)"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(GitXTheme.cardSurface(scheme: scheme))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.03), radius: 5, x: 0, y: 2)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            // Pinned quick-navigation cards (always visible above scroll area)
            let dirtyCount = store.dirtyCount
            HStack(spacing: 8) {
                quickNavCard(
                    title: lang.t("全局总览", "Overview"),
                    icon: "square.grid.2x2.fill",
                    tint: GitXTheme.editor.accent,
                    badge: dirtyCount > 0 ? "\(dirtyCount)" : nil,
                    isSelected: session.selectedDestination == .dashboard
                ) {
                    session.selectedDestination = .dashboard
                }

                quickNavCard(
                    title: lang.t("数据统计", "Stats"),
                    icon: "chart.bar.xaxis",
                    tint: Color(hex: 0x39B87A),
                    badge: (store.globalStats?.todayCommits ?? 0) > 0 ? "+\(store.globalStats!.todayCommits)" : nil,
                    isSelected: session.selectedDestination == .globalStats
                ) {
                    session.selectedDestination = .globalStats
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Rectangle()
                .fill(GitXTheme.cardBorder(scheme: scheme))
                .frame(height: 1)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)

            ScrollView {
                VStack(spacing:0) {
                    repositories
                    if store.showRepoRefDrawer, case let .repository(id) = session.selectedDestination,
                       let repo = store.repositories.first(where:{ $0.id == id }) {
                        let model = store.workspaceModel(for:repo)
                        if session.host != nil {
                            Divider().padding(.horizontal,12)
                            RepoRefDrawerView(model:model).id(id)
                        }
                    }
                }
            }

            Rectangle()
                .fill(GitXTheme.cardBorder(scheme: scheme))
                .frame(height: 1)

            // Repository controls
            HStack(spacing: 5) {
                Button {
                    showAddPopover.toggle()
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(lang.t("添加", "Add"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(GitXTheme.editor.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background {
                        Capsule(style: .continuous)
                            .fill(GitXTheme.editor.selection)
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(GitXTheme.editor.accent.opacity(scheme == .dark ? 0.35 : 0.25), lineWidth: 1)
                            }
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAddPopover, arrowEdge: .top) {
                    AddRepoPopoverContent(isPresented: $showAddPopover)
                        .glassPopoverSurface()
                        .environment(store)
                        .environment(\.appLanguage, lang)
                }

                Spacer(minLength: 4)

                SidebarRefreshButton(
                    isRefreshing: store.isRefreshingStatuses,
                    isCurrentlyRefreshing: { store.isRefreshingStatuses },
                    help: lang.t("刷新所有仓库状态 (⌘R)", "Refresh All Repositories (⌘R)")
                ) {
                    Task { await store.refreshAllStatuses() }
                }

                GlassCircleIconButton(
                    symbol: "gearshape",
                    size: 28,
                    iconSize: 12,
                    help: lang.t("设置 (⌘,)", "Settings (⌘,)")
                ) {
                    store.presentSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background {
            GitXTheme.sidebarBackground(scheme: scheme)
                .ignoresSafeArea()
        }
        .sheet(item: $sidebarRemoveTarget) { target in
            RemoveWorktreeSheet(model: target.model, worktree: target.worktree)
        }
    }

    private var repositories: some View {

                LazyVStack(alignment: .leading, spacing: 3) {
                    // Pinned repositories
                    let pinned = filteredRepos(store.topLevelRepositories.filter(\.isPinned))
                    if !pinned.isEmpty {
                        sectionHeader(lang.t("已置顶", "Pinned"), count: pinned.count, isDropTargeted: dropTargetPinned)
                            .onDrop(
                                of: [.plainText],
                                delegate: makeDropDelegate(
                                    toGroup: nil,
                                    pin: true,
                                    onTargetChange: { targeted in dropTargetPinned = targeted }
                                )
                            )

                        ForEach(pinned) { repo in
                            repoRow(repo)
                        }
                        Spacer().frame(height: 6)
                    }

                    // Grouped repositories (placed above ungrouped so folders are immediately visible)
                    ForEach(store.groups) { group in
                        let groupRepos = filteredRepos(store.topLevelRepositories.filter { $0.groupId == group.id && !$0.isPinned })
                        let isGroupTargeted = dropTargetGroupId == group.id

                        if !groupRepos.isEmpty || sidebarSearch.isEmpty {
                            HStack(spacing: 7) {
                                Image(systemName: group.isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(isGroupTargeted ? Color(hex: 0x3B82F6) : Color.secondary.opacity(0.65))
                                    .frame(width: 10)

                                ZStack {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isGroupTargeted ? Color(hex: 0x3B82F6).opacity(0.22) : GitXTheme.editor.accent.opacity(scheme == .dark ? 0.16 : 0.11))
                                        .frame(width: 20, height: 20)
                                    Image(systemName: group.isExpanded ? "folder.fill" : "folder")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(isGroupTargeted ? Color(hex: 0x3B82F6) : (scheme == .dark ? Color(hex: 0x7AB0FF) : Color(hex: 0x3B82F6)))
                                }

                                Text(group.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(isGroupTargeted ? Color(hex: 0x3B82F6) : .primary.opacity(0.8))

                                Spacer()

                                Text("\(groupRepos.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isGroupTargeted ? Color(hex: 0x3B82F6) : .secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        isGroupTargeted ? Color(hex: 0x3B82F6).opacity(0.18) : GitXTheme.subtleFill(scheme: scheme),
                                        in: Capsule()
                                    )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isGroupTargeted ? Color(hex: 0x3B82F6).opacity(0.12) : Color.clear)
                                    .overlay {
                                        if isGroupTargeted {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(Color(hex: 0x3B82F6).opacity(0.65), lineWidth: 1.5)
                                        }
                                    }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .onTapGesture {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                    store.toggleGroupExpanded(group.id)
                                }
                            }
                            .onDrop(
                                of: [.plainText],
                                delegate: makeDropDelegate(
                                    toGroup: group.id,
                                    pin: false,
                                    onTargetChange: { targeted in
                                        withAnimation(.easeInOut(duration: 0.14)) {
                                            dropTargetGroupId = targeted ? group.id : (dropTargetGroupId == group.id ? nil : dropTargetGroupId)
                                        }
                                    }
                                )
                            )
                            .glassActions {
                                Button(lang.t("删除分组（保留仓库）", "Delete Group (Keep Repos)"), systemImage: "trash", role: .destructive) {
                                    store.deleteGroup(group.id)
                                }
                            }

                            if group.isExpanded || !sidebarSearch.isEmpty {
                                if groupRepos.isEmpty && sidebarSearch.isEmpty {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.down.doc")
                                            .font(.system(size: 10.5))
                                        Text(lang.t("拖拽仓库到此分组", "Drag repositories here"))
                                            .font(.system(size: 10.5, weight: .medium))
                                    }
                                    .foregroundStyle(isGroupTargeted ? Color(hex: 0x3B82F6) : Color.secondary.opacity(0.75))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 8)
                                    .background {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isGroupTargeted ? Color(hex: 0x3B82F6).opacity(0.10) : GitXTheme.subtleFill(scheme: scheme).opacity(0.5))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .strokeBorder(
                                                        isGroupTargeted ? Color(hex: 0x3B82F6).opacity(0.7) : Color.secondary.opacity(0.22),
                                                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                                    )
                                            }
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .padding(.leading, 18)
                                    .padding(.trailing, 4)
                                    .padding(.vertical, 2)
                                    .onDrop(
                                        of: [.plainText],
                                        delegate: makeDropDelegate(
                                            toGroup: group.id,
                                            pin: false,
                                            onTargetChange: { targeted in
                                                withAnimation(.easeInOut(duration: 0.14)) {
                                                    dropTargetGroupId = targeted ? group.id : (dropTargetGroupId == group.id ? nil : dropTargetGroupId)
                                                }
                                            }
                                        )
                                    )
                                } else {
                                    ForEach(groupRepos) { repo in
                                        repoRow(repo, indent: 12)
                                    }
                                }
                            }

                            Spacer().frame(height: 5)
                        }
                    }

                    // Ungrouped repositories (always show header when groups exist so users can drag out)
                    let ungrouped = filteredRepos(store.topLevelRepositories.filter { $0.groupId == nil && !$0.isPinned })
                    if !ungrouped.isEmpty || !store.groups.isEmpty {
                        sectionHeader(
                            store.groups.isEmpty ? (store.sshRoute?.remote.host ?? lang.t("本地仓库", "Repositories")) : lang.t("未分组", "Ungrouped"),
                            count: ungrouped.count,
                            isDropTargeted: dropTargetUngrouped
                        )
                        .onDrop(
                            of: [.plainText],
                            delegate: makeDropDelegate(
                                toGroup: nil,
                                pin: false,
                                onTargetChange: { targeted in dropTargetUngrouped = targeted }
                            )
                        )

                        ForEach(ungrouped) { repo in
                            repoRow(repo)
                        }
                    }

                    if store.topLevelRepositories.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "tray")
                                .font(.system(size: 22))
                                .foregroundStyle(.tertiary)
                            Text(lang.t("还没有仓库", "No Repositories"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            if store.sshRoute == nil && SourcetreeImporter.canImport() {
                                Button(lang.t("一键导入 Sourcetree", "Import from Sourcetree")) {
                                    store.showSourcetreeImportSheet = true
                                }
                                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 5, size: .regular))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
    }

    private func makeDropDelegate(
        toGroup groupId: UUID?,
        before targetRepoId: UUID? = nil,
        pin: Bool,
        onTargetChange: @escaping (Bool) -> Void
    ) -> SidebarRepoDropDelegate {
        SidebarRepoDropDelegate(
            draggingRepoId: $draggingRepoId,
            onTargetChange: onTargetChange,
            onPerformMove: { repoId in
                // Defer mutation to next main-queue turn so AppKit tears down the drag session
                // cleanly before SwiftUI moves the row into its destination group.
                dropTargetGroupId = nil
                dropTargetUngrouped = false
                dropTargetPinned = false
                dropTargetRepoId = nil
                draggingRepoId = nil

                DispatchQueue.main.async {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        store.moveRepository(repoId, toGroup: groupId, before: targetRepoId, pin: pin)
                        dropVersionByRepo[repoId, default: 0] += 1
                    }
                }
            }
        )
    }

    private func filteredRepos(_ list: [SavedRepository]) -> [SavedRepository] {
        let q = sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { repo in
            if repo.name.lowercased().contains(q) || repo.path.lowercased().contains(q) {
                return true
            }
            return store.childWorktrees(for: repo.id).contains { child in
                let branch = store.statusSummaries[child.id]?.currentBranch.lowercased() ?? ""
                return child.name.lowercased().contains(q)
                    || child.path.lowercased().contains(q)
                    || branch.contains(q)
            }
        }
    }

    private func quickNavCard(
        title: String,
        icon: String,
        tint: Color,
        badge: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : .primary.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(isSelected ? Color.white.opacity(0.92) : tint.opacity(0.16), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(GitXTheme.cardSurface(scheme: scheme)))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isSelected ? Color.white.opacity(0.28) : GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                    }
                    .shadow(color: isSelected ? tint.opacity(0.28) : Color.black.opacity(scheme == .dark ? 0.14 : 0.03), radius: isSelected ? 8 : 4, x: 0, y: 2)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String, count: Int, isDropTargeted: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDropTargeted ? Color(hex: 0x3B82F6) : .secondary)
            Spacer()
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(isDropTargeted ? Color(hex: 0x3B82F6) : Color.secondary.opacity(0.75))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isDropTargeted ? Color(hex: 0x3B82F6).opacity(0.12) : Color.clear)
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(hex: 0x3B82F6).opacity(0.6), lineWidth: 1.2)
                    }
                }
        }
        .contentShape(Rectangle())
    }

    private func repoRow(_ repo: SavedRepository, indent: CGFloat = 0) -> some View {
        let isSelected = session.selectedDestination == .repository(repo.id)
        let summary = store.statusSummaries[repo.id]
        let isInsertTarget = dropTargetRepoId == repo.id
        let accent = GitXTheme.editor.accent
        let children = store.childWorktrees(for: repo.id)
        let query = sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searchMatchedChildren: [SavedRepository] = query.isEmpty ? children : children.filter { child in
            let branch = store.statusSummaries[child.id]?.currentBranch.lowercased() ?? ""
            return child.name.lowercased().contains(query)
                || child.path.lowercased().contains(query)
                || branch.contains(query)
        }
        let hasSelectedChild = children.contains { session.selectedDestination == .repository($0.id) }
        let isExpanded = !children.isEmpty && (
            expandedWorktreeParentIds.contains(repo.id)
                || hasSelectedChild
                || (!query.isEmpty && !searchMatchedChildren.isEmpty)
        )
        let visibleChildren = (!query.isEmpty && !searchMatchedChildren.isEmpty) ? searchMatchedChildren : children

        return VStack(alignment: .leading, spacing: 2) {
            SidebarHoverableRow(isSelected: isSelected, accentColor: accent) {
                HStack(spacing: 9) {
                    RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 26, cornerRadius: 7, imagePath: store.iconPath(for: repo))

                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(repo.name)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(summary?.isMissing == true ? .secondary : .primary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if let summary, !summary.isMissing {
                                Text(summary.currentBranch)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            } else if summary?.isMissing == true {
                                Text(lang.t("路径失效", "Missing Path"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0xF59E0B))
                            }
                            if !children.isEmpty {
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                        if expandedWorktreeParentIds.contains(repo.id) {
                                            expandedWorktreeParentIds.remove(repo.id)
                                        } else {
                                            expandedWorktreeParentIds.insert(repo.id)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 2.5) {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 7.5, weight: .bold))
                                        Image(systemName: "rectangle.stack")
                                            .font(.system(size: 8.5, weight: .semibold))
                                        Text("\(children.count)")
                                            .font(.system(size: 9, weight: .bold, design: .rounded))
                                    }
                                    .foregroundStyle(Color(hex: 0x0EA5E9))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Color(hex: 0x0EA5E9).opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help(lang.t("展开/折叠关联工作树", "Expand/Collapse Linked Worktrees"))
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if let summary {
                        if summary.isMissing {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(hex: 0xF59E0B))
                        } else {
                            HStack(spacing: 3) {
                                if summary.aheadCount > 0 {
                                    Text("↑\(summary.aheadCount)")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color(hex: 0x3B82F6))
                                }
                                if summary.totalDirtyCount > 0 {
                                    Text("\(summary.totalDirtyCount)")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Color(hex: 0xF06A4E), in: Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 8 + indent)
                .padding(.trailing, 8)
                .padding(.vertical, 6.5)
            }
            .overlay(alignment: .top) {
                if isInsertTarget {
                    Capsule()
                        .fill(Color(hex: 0x3B82F6))
                        .frame(height: 2)
                        .padding(.leading, 8 + indent)
                        .padding(.trailing, 8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture {
                session.selectedDestination = .repository(repo.id)
            }
            .onDrag {
                draggingRepoId = repo.id
                return NSItemProvider(object: repo.id.uuidString as NSString)
            } preview: {
                HStack(spacing: 7) {
                    RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 20, cornerRadius: 5, imagePath: store.iconPath(for: repo))
                    Text(repo.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassFloatingSurface(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                }
            }
            .onDrop(
                of: [.plainText],
                delegate: makeDropDelegate(
                    toGroup: repo.groupId,
                    before: repo.id,
                    pin: repo.isPinned,
                    onTargetChange: { targeted in
                        withAnimation(.easeInOut(duration: 0.12)) {
                            dropTargetRepoId = targeted ? repo.id : (dropTargetRepoId == repo.id ? nil : dropTargetRepoId)
                        }
                    }
                )
            )
            .glassActions {
                Button(lang.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus") {
                    let newId = store.openNewWindow(with: repo.id)
                    store.presentWindow(newId)
                }
                Divider()
                Button(repo.isPinned ? lang.t("取消置顶", "Unpin Repository") : lang.t("置顶仓库", "Pin Repository"), systemImage: repo.isPinned ? "pin.slash" : "pin") {
                    store.togglePin(repo.id)
                }
                Button(lang.t("设置项目图标...", "Set Project Icon..."), systemImage: "photo") {
                    store.chooseRepositoryIconPanel(for: repo.id)
                }
                if repo.iconFileName != nil {
                    Button(lang.t("恢复默认图标", "Reset to Default Icon"), systemImage: "arrow.counterclockwise") {
                        store.resetRepositoryIcon(for: repo.id)
                    }
                }
                Button(store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程目录","Open Remote Folder"), systemImage: "folder") {
                    store.openInFinder(repo)
                }
                RepositoryExternalAppActions(store: store, path: repo.path)
                if !store.groups.isEmpty {
                    GlassSubmenu(lang.t("移动到分组", "Move to Group"), icon: "folder") {
                        Button(lang.t("未分组", "Ungrouped"), systemImage: "tray") { store.moveRepository(repo.id, toGroup: nil) }
                            .glassMenuSelected(repo.groupId == nil)
                        Divider()
                        ForEach(store.groups) { group in
                            Button(group.name, systemImage: "folder") { store.moveRepository(repo.id, toGroup: group.id) }
                                .glassMenuSelected(repo.groupId == group.id)
                        }
                    }
                }
                Divider()
                Button(lang.t("抓取远端 (Fetch)", "Fetch Remote"), systemImage: "arrow.triangle.2.circlepath") {
                    Task { await store.fetchSingleRepository(repo) }
                }
                Button(lang.t("从列表移除", "Remove from List"), systemImage: "minus.circle", role: .destructive) {
                    store.removeRepository(repo.id)
                }
            }

            if isExpanded {
                ForEach(visibleChildren) { child in
                    worktreeChildRow(child, parent: repo, indent: indent + 16)
                }
            }
        }
        .id("\(repo.id.uuidString)-\(dropVersionByRepo[repo.id] ?? 0)")
    }

    private func worktreeChildRow(_ child: SavedRepository, parent: SavedRepository, indent: CGFloat) -> some View {
        let isSelected = session.selectedDestination == .repository(child.id)
        let summary = store.statusSummaries[child.id]
        let label = (summary?.isMissing == false && !(summary?.currentBranch.isEmpty ?? true))
            ? summary!.currentBranch
            : child.name

        return SidebarHoverableRow(isSelected: isSelected, accentColor: Color(hex: 0x0EA5E9)) {
            HStack(spacing: 7) {
                Image(systemName: summary?.isMissing == true ? "exclamationmark.triangle.fill" : "rectangle.stack")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(summary?.isMissing == true ? Color(hex: 0xF59E0B) : Color(hex: 0x0EA5E9))
                    .frame(width: 16)

                Text(label)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(summary?.isMissing == true ? Color.secondary : Color.primary.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if let summary {
                    if summary.isMissing {
                        Text(lang.t("缺失", "Missing"))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xF59E0B))
                    } else {
                        HStack(spacing: 3) {
                            if summary.aheadCount > 0 {
                                Text("↑\(summary.aheadCount)")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color(hex: 0x3B82F6))
                            }
                            if summary.totalDirtyCount > 0 {
                                Text("\(summary.totalDirtyCount)")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color(hex: 0xF06A4E), in: Capsule())
                            }
                        }
                    }
                }
            }
            .padding(.leading, 10 + indent)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(child.abbreviatedPath)
        .onTapGesture {
            session.selectedDestination = .repository(child.id)
        }
        .glassActions {
            Button(lang.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus") {
                let newId = store.openNewWindow(with: child.id)
                store.presentWindow(newId)
            }
            Divider()
            Button(store.sshRoute == nil ? lang.t("在 Finder 中显示", "Reveal in Finder") : lang.t("打开远程目录","Open Remote Folder"), systemImage: "folder") {
                store.openInFinder(child)
            }
            RepositoryExternalAppActions(store: store, path: child.path)
            Divider()
            Button(lang.t("从侧边栏隐藏（不删除目录）", "Hide from Sidebar (Keep Directory)"), systemImage: "sidebar.left") {
                store.removeRepository(child.id)
            }
            Button(lang.t("移除工作树...", "Remove Worktree..."), systemImage: "trash", role: .destructive) {
                Task {
                    let parentModel = store.workspaceModel(for: parent)
                    if parentModel.worktrees.isEmpty {
                        await parentModel.loadWorktrees()
                    }
                    let canonicalChild = WorktreePathHelper.canonicalPath(child.path)
                    if let matched = parentModel.worktrees.first(where: { WorktreePathHelper.canonicalPath($0.path) == canonicalChild }) {
                        sidebarRemoveTarget = SidebarRemoveWorktreeTarget(model: parentModel, worktree: matched)
                    } else {
                        store.removeRepository(child.id)
                    }
                }
            }
        }
    }
}

// MARK: - Custom Add-Repository Popover

private struct AddRepoPopoverContent: View {
    @Binding var isPresented: Bool
    @Environment(AppStore.self) private var store
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(lang.t("添加仓库与分组", "Add Repositories & Groups"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 2)

            popoverRow(title: store.sshRoute == nil ? lang.t("添加已有本地仓库", "Add Existing Local Repository") : lang.t("添加 SSH 仓库","Add SSH Repository"), subtitle: store.sshRoute?.remote.host ?? lang.t("选择一个或多个 .git 目录", "Select one or more .git directories"), icon: "folder.badge.plus", tint: GitXTheme.editor.accent) {
                isPresented = false
                store.addLocalRepositoryPanel()
            }
            popoverRow(title: lang.t("从 URL 克隆仓库", "Clone from URL"), subtitle: lang.t("支持 HTTPS / SSH 地址", "Supports HTTPS / SSH URLs"), icon: "arrow.down.circle.fill", tint: Color(hex: 0x32B5AD)) {
                isPresented = false
                store.showCloneSheet = true
            }
            popoverRow(title: lang.t("初始化全新仓库", "Initialize New Repository"), subtitle: lang.t("在目标目录执行 git init", "Run git init in a folder"), icon: "plus.square.fill", tint: Color(hex: 0x39B87A)) {
                isPresented = false
                store.initNewRepositoryPanel()
            }

            Divider().padding(.vertical, 4).padding(.horizontal, 8)

            popoverRow(title: lang.t("扫描文件夹批量导入", "Scan Folder to Import"), subtitle: lang.t("自动发现多层级仓库", "Discover nested repositories"), icon: "doc.text.magnifyingglass", tint: Color(hex: 0xF29F3D)) {
                isPresented = false
                store.showScanSheet = true
            }
            if store.sshRoute == nil && SourcetreeImporter.canImport() {
                popoverRow(title: lang.t("从 Sourcetree 导入", "Import from Sourcetree"), subtitle: lang.t("保留原有分组与项目清单", "Keep original groups and repos"), icon: "square.and.arrow.down.on.square.fill", tint: Color(hex: 0x8A63F2)) {
                    isPresented = false
                    store.showSourcetreeImportSheet = true
                }
            }

            Divider().padding(.vertical, 4).padding(.horizontal, 8)

            popoverRow(title: lang.t("新建分组文件夹", "New Group Folder"), subtitle: lang.t("拖拽仓库即可归类整理", "Drag repositories to organize"), icon: "folder.badge.gearshape", tint: Color(hex: 0xEC5B8E)) {
                isPresented = false
                store.showNewGroupSheet = true
            }
        }
        .padding(8)
        .frame(width: 268)
    }

    private func popoverRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        AddPopoverItemRow(title: title, subtitle: subtitle, icon: icon, tint: tint, action: action)
    }
}

private struct AddPopoverItemRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(tint.opacity(scheme == .dark ? 0.22 : 0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
            .background { GlassMenuHighlight(hovered: isHovered) }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Isolated Hover Row

private struct SidebarHoverableRow<Content: View>: View {
    let isSelected: Bool
    let accentColor: Color
    @ViewBuilder let content: Content
    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(GitXTheme.editor.selection)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(accentColor.opacity(scheme == .dark ? 0.42 : 0.28), lineWidth: 1)
                        }
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.25 : 0.05),
                            radius: 6,
                            x: 0,
                            y: 2
                        )
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(GitXTheme.subtleFill(scheme: scheme))
                }
            }
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(accentColor)
                        .frame(width: 3, height: 18)
                        .padding(.leading, 2)
                }
            }
            .onHover { isHovered = $0 }
    }
}

private struct SidebarRepoDropDelegate: DropDelegate {
    @Binding var draggingRepoId: UUID?
    let onTargetChange: (Bool) -> Void
    let onPerformMove: (UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingRepoId != nil || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        onTargetChange(true)
    }

    func dropExited(info: DropInfo) {
        onTargetChange(false)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargetChange(false)

        if let id = draggingRepoId {
            onPerformMove(id)
            return true
        }

        guard let provider = info.itemProviders(for: [.plainText]).first else {
            return false
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let string = object as? String, let uuid = UUID(uuidString: string) else { return }
            DispatchQueue.main.async {
                onPerformMove(uuid)
            }
        }
        return true
    }
}

private struct SidebarRemoveWorktreeTarget: Identifiable {
    let id = UUID()
    let model: RepositoryWorkspaceModel
    let worktree: GitWorktree
}

private struct SidebarRefreshButton: View {
    let isRefreshing: Bool
    let isCurrentlyRefreshing: () -> Bool
    let help: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false
    @State private var spinAngle: Double = 0
    @State private var spinTask: Task<Void, Never>?

    var body: some View {
        Button {
            triggerSpinIfNeeded()
            action()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                // Offset before rotation so the circular arc's geometric center sits on the rotation pivot
                .offset(y: -1)
                .frame(width: 20, height: 20)
                .rotationEffect(.degrees(spinAngle))
                .frame(width: 28, height: 28)
                .background {
                    Circle()
                        .fill(
                            isHovered
                                ? (scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08))
                                : GitXTheme.subtleFill(scheme: scheme)
                        )
                        .shadow(
                            color: Color.black.opacity(isHovered ? (scheme == .dark ? 0.2 : 0.05) : 0),
                            radius: 4,
                            x: 0,
                            y: 1
                        )
                }
                .overlay {
                    Circle()
                        .strokeBorder(isHovered ? GitXTheme.cardBorder(scheme: scheme) : Color.clear, lineWidth: 1)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovered = $0 }
        .onAppear {
            if isCurrentlyRefreshing() {
                triggerSpinIfNeeded()
            }
        }
        .onChange(of: isRefreshing) { _, refreshing in
            if refreshing {
                triggerSpinIfNeeded()
            }
        }
        .onDisappear {
            spinTask?.cancel()
            spinTask = nil
        }
    }

    private func triggerSpinIfNeeded() {
        guard spinTask == nil else { return }
        spinTask = Task { @MainActor in
            defer { spinTask = nil }
            var halfTurns = 0
            while !Task.isCancelled {
                withAnimation(.linear(duration: 0.30)) {
                    spinAngle += 180
                }
                halfTurns += 1
                try? await Task.sleep(for: .milliseconds(300))
                if !isCurrentlyRefreshing() {
                    if halfTurns % 2 == 1 {
                        withAnimation(.easeOut(duration: 0.34)) {
                            spinAngle += 180
                        }
                        try? await Task.sleep(for: .milliseconds(340))
                    }
                    break
                }
            }
        }
    }
}
