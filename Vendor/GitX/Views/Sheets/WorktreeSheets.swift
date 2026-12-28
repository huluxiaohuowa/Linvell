import AppKit
import SwiftUI

// MARK: - Create Worktree Sheet

struct CreateWorktreeSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private enum ModeOption: String, CaseIterable, Identifiable {
        case newBranch
        case existingBranch
        case detachedHead

        var id: String { rawValue }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .newBranch: return lang.t("新建分支", "New Branch")
            case .existingBranch: return lang.t("已有分支", "Existing Branch")
            case .detachedHead: return lang.t("游离 HEAD", "Detached HEAD")
            }
        }
    }

    @State private var mode: ModeOption = .newBranch
    @State private var newBranchName: String = ""
    @State private var newBranchStartPoint: String = ""
    @State private var selectedExistingBranchId: String = ""
    @State private var detachedStartPoint: String = "HEAD"
    @State private var destinationPath: String = ""
    @State private var hasEditedPathManually: Bool = false
    @State private var openAfterCreate: Bool = true
    @State private var isSubmitting: Bool = false

    private var mainRepoPath: String {
        model.mainWorktree?.path ?? model.repository.path
    }

    private var selectedExistingBranch: GitBranch? {
        model.branches.first { $0.id == selectedExistingBranchId }
    }

    private var trimmedNewBranch: String {
        newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDestination: String {
        destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDetachedPoint: String {
        detachedStartPoint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentSuggestedLabel: String {
        switch mode {
        case .newBranch:
            return trimmedNewBranch
        case .existingBranch:
            guard let branch = selectedExistingBranch else { return "" }
            if branch.isRemote, let slash = branch.name.firstIndex(of: "/") {
                return String(branch.name[branch.name.index(after: slash)...])
            }
            return branch.name
        case .detachedHead:
            let point = trimmedDetachedPoint
            if point.count >= 8 && point.allSatisfy({ $0.isHexDigit }) {
                return "detached-\(point.prefix(7))"
            }
            return point.isEmpty ? "detached" : "detached-\(point)"
        }
    }

    private var validationError: String? {
        switch mode {
        case .newBranch:
            if trimmedNewBranch.isEmpty {
                return lang.t("请输入新分支名称", "Please enter a new branch name")
            }
            if trimmedNewBranch.contains(" ") {
                return lang.t("分支名称不能包含空格", "Branch name cannot contain spaces")
            }
            if model.localBranches.contains(where: { $0.name == trimmedNewBranch }) {
                return lang.t("本地已存在同名分支「\(trimmedNewBranch)」", "Local branch \"\(trimmedNewBranch)\" already exists")
            }
        case .existingBranch:
            guard let branch = selectedExistingBranch else {
                return lang.t("请选择一个分支", "Please select a branch")
            }
            if !branch.isRemote, let wt = model.worktreeByBranch[branch.name] {
                return lang.t(
                    "分支「\(branch.name)」已被工作树占用（\(wt.abbreviatedPath)）",
                    "Branch \"\(branch.name)\" is already checked out at \(wt.abbreviatedPath)"
                )
            }
        case .detachedHead:
            if trimmedDetachedPoint.isEmpty {
                return lang.t("请输入提交 Hash、标签或分支名", "Please enter a commit hash, tag, or branch")
            }
        }

        if trimmedDestination.isEmpty {
            return lang.t("请指定目标工作树目录", "Please specify a destination directory")
        }

        let route = SSHGitRoute.route(mainRepoPath)
        if route != nil && !trimmedDestination.hasPrefix("/") { return lang.t("请输入远程绝对路径","Enter an absolute remote path") }
        let canonicalDest = route?.wrap(trimmedDestination) ?? WorktreePathHelper.canonicalPath(trimmedDestination)
        if model.worktrees.contains(where: { WorktreePathHelper.canonicalPath($0.path) == canonicalDest }) {
            return lang.t("目标路径与现有工作树重叠", "Destination overlaps an existing worktree")
        }
        if WorktreePathHelper.canonicalPath(mainRepoPath) == canonicalDest {
            return lang.t("目标路径不能与主仓库目录相同", "Destination cannot match the main repository directory")
        }

        if route != nil { return nil }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: canonicalDest, isDirectory: &isDir) {
            if !isDir.boolValue {
                return lang.t("目标路径已存在且不是目录", "Destination exists and is not a directory")
            }
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: canonicalDest),
               !contents.filter({ $0 != ".DS_Store" }).isEmpty {
                return lang.t("目标目录已存在且不为空", "Destination directory already exists and is not empty")
            }
        }
        return nil
    }

    private var canSubmit: Bool {
        validationError == nil && !isSubmitting
    }

    var body: some View {
        let accentIndex = model.repository.accentIndex
        let accent = GitXTheme.accentColor(for: accentIndex)

        GlassSheetContainer(accentIndex: accentIndex) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "rectangle.stack.badge.plus", accentIndex: accentIndex)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(lang.t("新建工作树 (Worktree)", "New Worktree"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("在不切换当前分支的情况下，将分支或提交检出到独立目录", "Check out a branch or commit into a separate directory without switching"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                GlassPillSegmentedControl(
                    options: ModeOption.allCases,
                    selection: $mode,
                    label: { $0.title(in: lang) },
                    fullWidth: true
                )

                VStack(alignment: .leading, spacing: 13) {
                    switch mode {
                    case .newBranch:
                        newBranchFields
                    case .existingBranch:
                        existingBranchFields
                    case .detachedHead:
                        detachedHeadFields
                    }

                    GlassHairlineDivider()

                    GlassFieldRow(label: lang.t("目标目录", "Destination Directory")) {
                        HStack(spacing: 8) {
                            TextField(
                                lang.t("选择或输入工作树完整路径", "Enter or browse destination path"),
                                text: Binding(
                                    get: { destinationPath },
                                    set: { newValue in
                                        destinationPath = newValue
                                        hasEditedPathManually = true
                                    }
                                )
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .glassInputField(minHeight: 36)

                            if !SSHGitRoute.matches(mainRepoPath) {
                                Button(lang.t("浏览...", "Browse...")) { browseParentDirectory() }
                                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                            }
                        }
                    }

                    GlassHairlineDivider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.t("创建后在 Linvell 中打开", "Open in Linvell After Creating"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(lang.t("在当前窗口新标签页中立即挂载并打开该工作树", "Attach and open the new worktree as a tab in this window"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $openAfterCreate)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(accent)
                    }
                }
                .glassCard(cornerRadius: 16, padding: 16)

                if let error = validationError, !isSubmitting {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: 0xF59E0B))
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Color(hex: 0xF59E0B).opacity(scheme == .dark ? 0.16 : 0.10),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color(hex: 0xF59E0B).opacity(0.32), lineWidth: 1)
                    }
                }
            }
        } footer: {
            HStack(spacing: 10) {
                if isSubmitting {
                    ProgressView().controlSize(.small)
                    Text(lang.t("正在创建工作树...", "Creating worktree..."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSubmitting)
                Button(lang.t("创建工作树", "Create Worktree")) {
                    submit()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: accentIndex, size: .regular))
                .disabled(!canSubmit)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 520)
        .onAppear {
            configureInitialValues()
        }
        .onChange(of: mode) { _, _ in
            updateSuggestedDestinationIfNeeded()
        }
        .onChange(of: newBranchName) { _, _ in
            updateSuggestedDestinationIfNeeded()
        }
        .onChange(of: selectedExistingBranchId) { _, _ in
            updateSuggestedDestinationIfNeeded()
        }
        .onChange(of: detachedStartPoint) { _, _ in
            updateSuggestedDestinationIfNeeded()
        }
    }

    private var newBranchFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassFieldRow(label: lang.t("新分支名称", "New Branch Name")) {
                TextField(lang.t("例如：feat/worktree-ui", "e.g. feat/worktree-ui"), text: $newBranchName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .glassInputField(minHeight: 36)
                    .onSubmit {
                        if canSubmit { submit() }
                    }
            }

            GlassFieldRow(label: lang.t("基于分支或提交（可选）", "Start Point (optional)")) {
                HStack(spacing: 8) {
                    TextField(
                        lang.t("默认基于当前 HEAD", "Defaults to current HEAD"),
                        text: $newBranchStartPoint
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .glassInputField(minHeight: 34)

                    GlassDropdown {
                        Button(lang.t("当前 HEAD", "Current HEAD")) {
                            newBranchStartPoint = ""
                        }
                        .glassMenuSelected(newBranchStartPoint.isEmpty || newBranchStartPoint == "HEAD")
                        if !model.localBranches.isEmpty {
                            Divider()
                            GlassMenuSection(lang.t("本地分支", "Local Branches")) {
                                ForEach(model.localBranches) { branch in
                                    Button(branch.name) {
                                        newBranchStartPoint = branch.name
                                    }
                                    .glassMenuSelected(newBranchStartPoint == branch.name)
                                }
                            }
                        }
                        if !model.remoteBranches.isEmpty {
                            Divider()
                            GlassMenuSection(lang.t("远程分支", "Remote Branches")) {
                                ForEach(model.remoteBranches) { branch in
                                    Button(branch.name) {
                                        newBranchStartPoint = branch.name
                                    }
                                    .glassMenuSelected(newBranchStartPoint == branch.name)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 28, height: 34)
                            .glassFieldSurface(cornerRadius: 9)
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var existingBranchFields: some View {
        GlassFieldRow(label: lang.t("选择分支", "Select Branch")) {
            GlassDropdown {
                if !model.localBranches.isEmpty {
                    GlassMenuSection(lang.t("本地分支", "Local Branches")) {
                        ForEach(model.localBranches) { branch in
                            let occupied = model.worktreeByBranch[branch.name] != nil
                            Button {
                                if !occupied {
                                    selectedExistingBranchId = branch.id
                                }
                            } label: {
                                if occupied {
                                    Text("\(branch.name) (\(lang.t("已占用", "In Use")))")
                                } else {
                                    Text(branch.name)
                                }
                            }
                            .disabled(occupied)
                            .glassMenuSelected(selectedExistingBranchId == branch.id)
                        }
                    }
                }
                if !model.remoteBranches.isEmpty {
                    if !model.localBranches.isEmpty { Divider() }
                    GlassMenuSection(lang.t("远程分支（自动创建跟踪分支）", "Remote Branches (auto-track)")) {
                        ForEach(model.remoteBranches) { branch in
                            Button(branch.name) {
                                selectedExistingBranchId = branch.id
                            }
                            .glassMenuSelected(selectedExistingBranchId == branch.id)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: selectedExistingBranch?.isRemote == true ? "cloud" : "arrow.triangle.branch")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0x0EA5E9))
                    Text(selectedExistingBranch?.name ?? lang.t("请选择一个未被占用的分支...", "Choose an available branch..."))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selectedExistingBranch == nil ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .glassInputField(minHeight: 36)
            }
            .disabled(model.localBranches.isEmpty && model.remoteBranches.isEmpty)
        }
    }

    private var detachedHeadFields: some View {
        GlassFieldRow(label: lang.t("提交 Hash / 标签 / 分支", "Commit Hash / Tag / Branch")) {
            HStack(spacing: 8) {
                TextField("HEAD", text: $detachedStartPoint)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .glassInputField(minHeight: 36)
                    .onSubmit {
                        if canSubmit { submit() }
                    }

                GlassDropdown {
                    Button("HEAD") { detachedStartPoint = "HEAD" }
                        .glassMenuSelected(detachedStartPoint == "HEAD")
                    if !model.tags.isEmpty {
                        Divider()
                        GlassMenuSection(lang.t("标签", "Tags")) {
                            ForEach(model.tags.prefix(20)) { tag in
                                Button(tag.name) { detachedStartPoint = tag.name }
                                    .glassMenuSelected(detachedStartPoint == tag.name)
                            }
                        }
                    }
                    if !model.localBranches.isEmpty {
                        Divider()
                        GlassMenuSection(lang.t("本地分支", "Local Branches")) {
                            ForEach(model.localBranches) { branch in
                                Button(branch.name) { detachedStartPoint = branch.name }
                                    .glassMenuSelected(detachedStartPoint == branch.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 28, height: 36)
                        .glassFieldSurface(cornerRadius: 9)
                }
                .fixedSize()
            }
        }
    }

    private func configureInitialValues() {
        if let preset = model.worktreePresetBranch {
            let isOccupied = !preset.isRemote && model.worktreeByBranch[preset.name] != nil
            if isOccupied {
                mode = .newBranch
                newBranchStartPoint = preset.name
            } else {
                mode = .existingBranch
                selectedExistingBranchId = preset.id
            }
        } else if let startPoint = model.worktreeStartPoint, !startPoint.isEmpty {
            mode = .newBranch
            newBranchStartPoint = startPoint
            detachedStartPoint = startPoint
        } else {
            mode = .newBranch
            newBranchStartPoint = ""
            if let firstAvailable = model.localBranches.first(where: { model.worktreeByBranch[$0.name] == nil })
                ?? model.remoteBranches.first {
                selectedExistingBranchId = firstAvailable.id
            }
        }
        updateSuggestedDestinationIfNeeded()
    }

    private func updateSuggestedDestinationIfNeeded() {
        guard !hasEditedPathManually else { return }
        let label = currentSuggestedLabel
        if label.isEmpty {
            destinationPath = ""
        } else {
            destinationPath = SSHGitRoute.path(WorktreePathHelper.suggestedPath(mainRepoPath: mainRepoPath, branchOrLabel: label))
        }
    }

    private func browseParentDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = lang.t("选择目录", "Choose Folder")
        panel.message = lang.t("选择存放新工作树的父目录", "Choose the parent folder for the new worktree")
        let defaultParent = URL(fileURLWithPath: mainRepoPath).deletingLastPathComponent()
        panel.directoryURL = defaultParent

        guard panel.runModal() == .OK, let parentURL = panel.url else { return }
        let mainName = URL(fileURLWithPath: mainRepoPath).lastPathComponent
        let slug = WorktreePathHelper.sanitizedBranchSlug(currentSuggestedLabel)
        let folderName = slug.isEmpty ? "\(mainName)-worktree" : "\(mainName)-\(slug)"
        destinationPath = parentURL.appendingPathComponent(folderName).standardizedFileURL.path
        hasEditedPathManually = true
    }

    private func submit() {
        guard canSubmit else { return }
        let branchMode: WorktreeBranchMode
        switch mode {
        case .newBranch:
            let sp = newBranchStartPoint.trimmingCharacters(in: .whitespacesAndNewlines)
            branchMode = .newBranch(name: trimmedNewBranch, startPoint: sp.isEmpty ? nil : sp)
        case .existingBranch:
            guard let branch = selectedExistingBranch else { return }
            branchMode = .existingBranch(name: branch.name, isRemote: branch.isRemote)
        case .detachedHead:
            branchMode = .detachedHead(startPoint: trimmedDetachedPoint)
        }

        let targetPath = trimmedDestination
        let shouldOpen = openAfterCreate
        isSubmitting = true
        Task {
            let ok = await model.createWorktree(
                destinationPath: targetPath,
                mode: branchMode,
                openAfterCreate: shouldOpen
            )
            isSubmitting = false
            if ok {
                dismiss()
            }
        }
    }
}

// MARK: - Remove Worktree Sheet

struct RemoveWorktreeSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let worktree: GitWorktree
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var forceRemove: Bool = false
    @State private var deleteBranch: Bool = false
    @State private var isRemoving: Bool = false

    private var hasDirtyChanges: Bool { (worktree.dirtyCount ?? 0) > 0 }
    private var needsForce: Bool { hasDirtyChanges || worktree.isLocked }

    private var canDeleteLocalBranch: Bool {
        guard let branch = worktree.branch, !branch.isEmpty, !worktree.isDetached else { return false }
        let protected: Set<String> = ["main", "master"]
        return !protected.contains(branch)
    }

    private var canConfirm: Bool {
        if needsForce && !forceRemove { return false }
        return !isRemoving
    }

    var body: some View {
        GlassSheetContainer(accentIndex: 0) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "trash.fill", accentIndex: 0)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(lang.t("移除工作树", "Remove Worktree"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("此操作会从磁盘删除工作树目录及其未提交改动", "This removes the worktree directory from disk"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: worktree.isPrunable ? "exclamationmark.triangle.fill" : "rectangle.stack.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(worktree.isPrunable ? Color(hex: 0xF59E0B) : Color(hex: 0x0EA5E9))
                        Text(worktree.displayTitle)
                            .font(.system(size: 13.5, weight: .bold))
                        Spacer()
                        if worktree.isCurrent {
                            StatusBadgePill(text: lang.t("当前", "Current"), tint: Color(hex: 0x10B981), filled: true)
                        }
                        if worktree.isLocked {
                            StatusBadgePill(text: lang.t("已锁定", "Locked"), icon: "lock.fill", tint: Color(hex: 0xF59E0B))
                        }
                        if worktree.isPrunable {
                            StatusBadgePill(text: lang.t("目录已丢失", "Missing"), tint: Color(hex: 0xEF4444))
                        } else if let dirty = worktree.dirtyCount, dirty > 0 {
                            StatusBadgePill(text: lang.t("\(dirty) 处改动", "\(dirty) dirty"), tint: Color(hex: 0xF06A4E))
                        }
                    }

                    Text(worktree.abbreviatedPath)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    if let reason = worktree.lockReason, !reason.isEmpty {
                        Text(lang.t("锁定原因：\(reason)", "Lock reason: \(reason)"))
                            .font(.system(size: 11))
                            .foregroundStyle(Color(hex: 0xD97706))
                    }
                }
                .glassCard(cornerRadius: 14, padding: 14)

                if needsForce {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xEF4444))
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(lang.t("检测到风险状态", "Warning"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xEF4444))
                            Text(
                                worktree.isLocked && hasDirtyChanges
                                    ? lang.t("此工作树处于锁定状态且包含未提交改动，必须勾选「强制移除」才能继续。", "This worktree is locked and has uncommitted changes. Enable force remove to proceed.")
                                    : (worktree.isLocked
                                        ? lang.t("此工作树已被锁定，勾选「强制移除」将先解锁再删除。", "This worktree is locked. Force remove will unlock and remove it.")
                                        : lang.t("此工作树存在未提交的修改，勾选「强制移除」会永久丢弃这些改动。", "This worktree has uncommitted changes. Force remove will permanently discard them."))
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.86))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(
                        Color(hex: 0xEF4444).opacity(scheme == .dark ? 0.16 : 0.09),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(hex: 0xEF4444).opacity(0.32), lineWidth: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.t("强制移除 (--force)", "Force Remove (--force)"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text(lang.t("忽略未提交改动或锁定状态并强制删除", "Ignore uncommitted changes or lock state"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $forceRemove)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Color(hex: 0xEF4444))
                    }

                    if canDeleteLocalBranch, let branch = worktree.branch {
                        GlassHairlineDivider()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lang.t("同时删除本地分支「\(branch)」", "Also delete local branch \"\(branch)\""))
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(lang.t("若分支尚未合并且未勾选强制移除，分支将被保留", "Unmerged branch will be kept unless force remove is enabled"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $deleteBranch)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(Color(hex: 0xEF4444))
                        }
                    }
                }
                .glassCard(cornerRadius: 14, padding: 14)
            }
        } footer: {
            HStack(spacing: 10) {
                if isRemoving {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRemoving)
                Button(lang.t("移除工作树", "Remove Worktree")) {
                    submit()
                }
                .buttonStyle(GlassDestructiveButtonStyle(filled: true, size: .regular))
                .disabled(!canConfirm)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 460)
    }

    private func submit() {
        guard canConfirm else { return }
        isRemoving = true
        let force = forceRemove
        let shouldDeleteBranch = canDeleteLocalBranch && deleteBranch
        Task {
            await model.removeWorktree(worktree, force: force, deleteBranch: shouldDeleteBranch)
            isRemoving = false
            dismiss()
        }
    }
}

// MARK: - Lock Worktree Sheet

struct LockWorktreeSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let worktree: GitWorktree
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var reason: String = ""
    @State private var isSubmitting: Bool = false

    var body: some View {
        GlassSheetContainer(accentIndex: 2) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "lock.fill", accentIndex: 2)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(lang.t("锁定工作树", "Lock Worktree"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("锁定后可防止误删或被 git worktree prune 清理", "Prevent accidental removal or pruning"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: 0x0EA5E9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(worktree.displayTitle)
                            .font(.system(size: 13, weight: .semibold))
                        Text(worktree.abbreviatedPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                }
                .padding(.bottom, 2)

                GlassFieldRow(label: lang.t("锁定原因（可选）", "Lock Reason (optional)")) {
                    TextField(
                        lang.t("例如：正在进行长耗时编译或外置磁盘离线", "e.g. Long build running or drive disconnected"),
                        text: $reason
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .glassInputField(minHeight: 36)
                    .onSubmit {
                        submit()
                    }
                }
            }
            .glassCard(cornerRadius: 16, padding: 16)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSubmitting)
                Button(lang.t("确认锁定", "Lock Worktree")) {
                    submit()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 2, size: .regular))
                .disabled(isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420)
    }

    private func submit() {
        guard !isSubmitting else { return }
        isSubmitting = true
        let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await model.lockWorktree(worktree, reason: note.isEmpty ? nil : note)
            isSubmitting = false
            dismiss()
        }
    }
}
