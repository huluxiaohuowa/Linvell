import AppKit
import SwiftUI

struct RepoRefDrawerView: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var localExpanded = true
    @State private var remoteExpanded = false
    @State private var stashesExpanded = true
    @State private var tagsExpanded = false
    @Environment(WindowSession.self) private var session
    @State private var worktreesExpanded = false
    @State private var modulesExpanded = false
    @State private var modulePaths: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Local Branches
            drawerSection(
                title: lang.t("本地分支", "Local Branches"),
                icon: "arrow.triangle.branch",
                count: model.localBranches.count,
                tint: Color(hex: 0x10B981),
                isExpanded: $localExpanded,
                addHelp: lang.t("新建分支", "New Branch")
            ) {
                model.openCreateBranchSheet()
            } content: {
                ForEach(model.localBranches) { branch in
                    branchRow(branch)
                }
            }

            // Worktrees
            drawerSection(
                title: lang.t("工作树", "Worktrees"),
                icon: "rectangle.stack",
                count: model.worktrees.count,
                tint: Color(hex: 0x0EA5E9),
                isExpanded: $worktreesExpanded,
                addHelp: lang.t("新建工作树", "New Worktree")
            ) {
                model.worktreeStartPoint = nil
                model.worktreePresetBranch = nil
                model.showCreateWorktreeSheet = true
            } content: {
                if model.worktrees.isEmpty {
                    Text(lang.t("暂无工作树", "No worktrees"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.worktrees) { worktree in
                        worktreeRow(worktree)
                    }
                }
            }

            if let host = session.host {
                VStack(spacing:3) {
                    HStack(spacing:5) {
                        Button { modulesExpanded.toggle() } label: {
                            Image(systemName:modulesExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size:8.5,weight:.bold)).frame(width:10).foregroundStyle(.tertiary)
                        }
                        Button {
                            modulesExpanded = true
                            host.invoke("submodules")
                        } label: {
                            HStack(spacing:5) {
                                Image(systemName:"shippingbox").foregroundStyle(.orange)
                                Text(lang.t("子模块","Submodules"))
                                Text(String(modulePaths.count)).foregroundStyle(.tertiary)
                                Spacer(minLength:0)
                            }.contentShape(Rectangle())
                        }
                        GlassCircleIconButton(symbol:"plus",size:22,iconSize:10,
                            help:lang.t("添加子模块","Add Submodule")) { host.invoke("addSubmodule") }
                    }
                    .buttonStyle(.plain).font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary).padding(.horizontal,4).padding(.vertical,2)
                    .background(session.editorPanel == .submodules ? GitXTheme.editor.selection : Color.clear,
                                in:RoundedRectangle(cornerRadius:6))
                    if modulesExpanded {
                        ForEach(modulePaths,id:\.self) { path in
                            Button { host.invoke("submodules",path:path) } label: {
                                Label(path,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }
                            .font(.system(size:11.5)).buttonStyle(.plain).help(path)
                            .padding(.leading,18).padding(.vertical,3)
                        }
                    }
                }
                .onChange(of:session.editorPanel,initial:true) { _,panel in
                    if panel == .submodules { modulesExpanded = true }
                }
                .task(id:session.moduleRevision) {
                    let root = model.repository.path
                    guard SSHGitRoute.matches(root) || FileManager.default.fileExists(atPath:root+"/.gitmodules") else { modulePaths = []; return }
                    let result = try? await GitRunner.shared.run(args:["config","-z","--file",".gitmodules","--get-regexp",#"^submodule\..*\.path$"#],in:root)
                    guard !Task.isCancelled else { return }
                    modulePaths = (result?.stdout ?? "").split(separator:"\0").compactMap { field -> String? in
                        guard let newline = field.firstIndex(of:"\n") else { return nil }
                        return String(field[field.index(after:newline)...])
                    }.sorted()
                }
            }

            // Stashes
            drawerSection(
                title: lang.t("已贮藏", "Stashes"),
                icon: "archivebox",
                count: model.stashes.count,
                tint: Color(hex: 0x8B5CF6),
                isExpanded: $stashesExpanded,
                addHelp: lang.t("保存贮藏", "Save Stash")
            ) {
                model.showSaveStashSheet = true
            } content: {
                if model.stashes.isEmpty {
                    Text(lang.t("暂无贮藏", "No stashes"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.stashes) { stash in
                        stashRow(stash)
                    }
                }
            }

            // Remote Branches
            if !model.remoteBranches.isEmpty {
                drawerSection(
                    title: lang.t("远程分支", "Remote Branches"),
                    icon: "cloud",
                    count: model.remoteBranches.count,
                    tint: Color(hex: 0x3B82F6),
                    isExpanded: $remoteExpanded
                ) {
                    ForEach(model.remoteBranches) { branch in
                        branchRow(branch)
                    }
                }
            }

            // Tags
            drawerSection(
                title: lang.t("标签", "Tags"),
                icon: "tag",
                count: model.tags.count,
                tint: Color(hex: 0xF59E0B),
                isExpanded: $tagsExpanded,
                addHelp: lang.t("新建标签", "New Tag")
            ) {
                model.tagTargetHash = nil
                model.showCreateTagSheet = true
            } content: {
                if model.tags.isEmpty {
                    Text(lang.t("暂无标签", "No tags"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.tags.prefix(30)) { tag in
                        tagRow(tag)
                    }
                }
            }
        }
        .padding(10)
        .onAppear {
            if model.worktrees.count > 1 {
                worktreesExpanded = true
            }
        }
        .onChange(of: model.worktrees.count) { _, newCount in
            if newCount > 1 && !worktreesExpanded {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    worktreesExpanded = true
                }
            }
        }
    }

    private func drawerSection<Content: View>(
        title: String,
        icon: String,
        count: Int,
        tint: Color,
        isExpanded: Binding<Bool>,
        addHelp: String? = nil,
        onAdd: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        isExpanded.wrappedValue.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 10)
                        Image(systemName: icon)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("\(count)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let onAdd {
                    GlassCircleIconButton(
                        symbol: "plus",
                        size: 22,
                        iconSize: 10,
                        help: addHelp ?? lang.t("新建", "New"),
                        action: onAdd
                    )
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            if isExpanded.wrappedValue {
                VStack(alignment: .leading, spacing: 1) {
                    content()
                }
            }
        }
    }

    private func branchRow(_ branch: GitBranch) -> some View {
        let occupied = (!branch.isRemote && !branch.isCurrent) ? model.worktreeByBranch[branch.name] : nil

        return DrawerHoverRow(isActive: branch.isCurrent) {
            HStack(spacing: 6.5) {
                Image(systemName: branch.isCurrent ? "checkmark.circle.fill" : (branch.isRemote ? "cloud" : "arrow.triangle.branch"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(branch.isCurrent ? Color(hex: 0x10B981) : (branch.isRemote ? Color(hex: 0x3B82F6) : Color.secondary))
                    .frame(width: 13)
                Text(branch.name)
                    .font(.system(size: 12, weight: branch.isCurrent ? .bold : .regular))
                    .foregroundStyle(branch.isCurrent ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(branch.name)
                Spacer(minLength: 2)
                if let occupied {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x0EA5E9))
                        .help(lang.t("已在工作树检出：\(occupied.abbreviatedPath)", "Checked out at \(occupied.abbreviatedPath)"))
                }
                if branch.ahead > 0 {
                    Text("↑\(branch.ahead)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x3B82F6))
                }
                if branch.behind > 0 {
                    Text("↓\(branch.behind)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture(count: 2) {
            if branch.isRemote {
                Task { await model.activateRemote(branch) }
            } else if let occupied {
                Task { _ = await store.openWorktree(occupied, from: model.repository, inNewWindow: false) }
            } else if !branch.isCurrent {
                Task { await model.checkoutBranch(branch.name) }
            }
        }
        .glassActions {
            if let occupied {
                Button(lang.t("跳转到工作树", "Open Worktree"), systemImage: "rectangle.stack") {
                    Task { _ = await store.openWorktree(occupied, from: model.repository, inNewWindow: false) }
                }
                Button(lang.t("基于此分支新建工作树...", "New Worktree from Branch..."), systemImage: "plus.rectangle.on.rectangle") {
                    model.worktreeStartPoint = nil
                    model.worktreePresetBranch = branch
                    model.showCreateWorktreeSheet = true
                }
                Button(lang.t("合并到当前分支", "Merge into Current Branch"), systemImage: "arrow.triangle.merge") {
                    Task { await model.mergeBranch(branch.name) }
                }
                Button(lang.t("变基当前分支到此分支", "Rebase Current Branch onto This"), systemImage: "arrow.triangle.swap") {
                    Task { await model.rebaseOnto(branchName: branch.name, autoStash: !model.changes.isEmpty) }
                }
                Button(lang.t("交互式变基到此分支…", "Interactive Rebase onto This…"), systemImage: "list.bullet.indent") {
                    model.openInteractiveRebase(baseRef: branch.name, displayName: branch.name)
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
                Button(lang.t("基于此分支新建工作树...", "New Worktree from Branch..."), systemImage: "plus.rectangle.on.rectangle") {
                    model.worktreeStartPoint = nil
                    model.worktreePresetBranch = branch
                    model.showCreateWorktreeSheet = true
                }
                Button(lang.t("合并到当前分支", "Merge into Current Branch"), systemImage: "arrow.triangle.merge") {
                    Task { await model.mergeBranch(branch.name) }
                }
                Button(lang.t("变基当前分支到此分支", "Rebase Current Branch onto This"), systemImage: "arrow.triangle.swap") {
                    Task { await model.rebaseOnto(branchName: branch.name, autoStash: !model.changes.isEmpty) }
                }
                Button(lang.t("交互式变基到此分支…", "Interactive Rebase onto This…"), systemImage: "list.bullet.indent") {
                    model.openInteractiveRebase(baseRef: branch.name, displayName: branch.name)
                }
                if !branch.isRemote {
                    Divider()
                    Button(lang.t("删除分支", "Delete Branch"), systemImage: "trash", role: .destructive) {
                        Task { await model.deleteBranch(branch.name) }
                    }
                }
            } else {
                Button(lang.t("基于当前新建分支...", "New Branch from Here..."), systemImage: "plus.circle") {
                    model.openCreateBranchSheet()
                }
                Button(lang.t("基于此分支新建工作树...", "New Worktree from Branch..."), systemImage: "plus.rectangle.on.rectangle") {
                    model.worktreeStartPoint = nil
                    model.worktreePresetBranch = branch
                    model.showCreateWorktreeSheet = true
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
            Divider()
            Button(lang.t("复制分支名", "Copy Branch Name"), systemImage: "doc.on.doc") {
                model.copyToClipboard(branch.name, label: lang.t("已复制分支名", "Copied branch name"))
            }
        }
    }

    private func worktreeRow(_ worktree: GitWorktree) -> some View {
        let rowIcon: String = worktree.isPrunable
            ? "exclamationmark.triangle.fill"
            : (worktree.isMain ? "house.fill" : "rectangle.stack.fill")
        let rowTint: Color = worktree.isPrunable
            ? Color(hex: 0xF59E0B)
            : (worktree.isCurrent ? Color(hex: 0x10B981) : Color(hex: 0x0EA5E9))

        return DrawerHoverRow(isActive: worktree.isCurrent) {
            HStack(spacing: 6) {
                Image(systemName: rowIcon)
                    .font(.system(size: 10))
                    .foregroundStyle(rowTint)
                    .frame(width: 13)
                Text(worktree.displayTitle)
                    .font(.system(size: 11.5, weight: worktree.isCurrent ? .bold : .regular))
                    .foregroundStyle(worktree.isPrunable ? Color(hex: 0xD97706) : (worktree.isCurrent ? Color.primary : Color.primary.opacity(0.84)))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
                if worktree.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Color(hex: 0xF59E0B))
                        .help(worktree.lockReason ?? lang.t("已锁定", "Locked"))
                }
                if let dirty = worktree.dirtyCount, dirty > 0 {
                    Circle()
                        .fill(Color(hex: 0xF06A4E))
                        .frame(width: 5.5, height: 5.5)
                        .help(lang.t("\(dirty) 处改动", "\(dirty) uncommitted changes"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help(worktree.abbreviatedPath)
        .onTapGesture(count: 2) {
            if !worktree.isCurrent && !worktree.isPrunable && !worktree.isBare {
                Task { _ = await store.openWorktree(worktree, from: model.repository, inNewWindow: false) }
            }
        }
        .glassContextMenu {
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
                    action: {
                        if store.sshRoute != nil { store.activeSession.host?.onRemoteDirectory?(SSHGitRoute.path(worktree.path),false); return }
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: worktree.path)])
                    }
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
                if !worktree.isPrunable && !worktree.isLocked,let host = session.host {
                    entries.append(.action(GlassMenuAction(
                        title:lang.t("完成工作树…","Finish Worktree…"),icon:"checkmark.circle",
                        tint:GitXTheme.editor.accent,action:{ host.invoke("finishGitWorktree",path:worktree.path) }
                    )))
                }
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
                    icon: .symbol(rowIcon, rowTint)
                ),
                width: 236,
                entries: entries
            )
        }
    }

    private func stashRow(_ stash: GitStash) -> some View {
        DrawerHoverRow(isActive: false) {
            HStack(spacing: 6.5) {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(hex: 0x8B5CF6))
                    .frame(width: 13)
                Text(stash.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.primary.opacity(0.84))
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture {
            session.dismissPanel()
            model.branchesSubTab = .stashes
            model.selectedTab = .branches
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

    private func tagRow(_ tag: GitTag) -> some View {
        DrawerHoverRow(isActive: false) {
            HStack(spacing: 6.5) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(hex: 0xF59E0B))
                    .frame(width: 13)
                Text(tag.name)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.primary.opacity(0.84))
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .glassActions {
            GlassSubmenu(lang.t("版本对比", "Compare"), icon: "arrow.triangle.branch") {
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
            }
            Divider()
            Button(lang.t("推送标签", "Push Tag"), systemImage: "arrow.up.circle") { Task { await model.pushTag(tag.name) } }
            Button(lang.t("复制标签名", "Copy Tag Name"), systemImage: "doc.on.doc") { model.copyToClipboard(tag.name, label: lang.t("已复制标签名", "Copied tag name")) }
            Divider()
            Button(lang.t("删除标签", "Delete Tag"), systemImage: "trash", role: .destructive) { Task { await model.deleteTag(tag.name) } }
        }
    }
}

private struct DrawerHoverRow<Content: View>: View {
    let isActive: Bool
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        content
            .background(
                isActive
                    ? Color(hex: 0x10B981).opacity(scheme == .dark ? 0.16 : 0.11)
                    : (isHovered ? GitXTheme.subtleFill(scheme: scheme) : Color.clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .onHover { isHovered = $0 }
    }
}
