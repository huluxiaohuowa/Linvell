import Observation
import SwiftUI

@Observable
@MainActor
private final class CompareRevisionsViewModel {
    enum LeftPaneTab: String, CaseIterable, Identifiable {
        case files
        case commits

        var id: String { rawValue }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .files: return lang.t("差异文件", "Files")
            case .commits: return lang.t("差异提交", "Commits")
            }
        }
    }

    let repoPath: String
    var base: CompareEndpoint
    var target: CompareEndpoint
    var mode: CompareDiffMode

    var leftTab: LeftPaneTab = .files
    var fileFilterText: String = "" {
        didSet { rebuildFileLists() }
    }
    var useTreeView: Bool = false {
        didSet { rebuildFileLists() }
    }
    var collapsedDirs: Set<String> = [] {
        didSet { rebuildFileLists() }
    }

    var summary: CompareSummary?
    private(set) var filteredFiles: [CompareFileStat] = []
    private(set) var treeRows: [FlatCompareTreeRow] = []

    var selectedFile: CompareFileStat?
    var selectedDiffFiles: [DiffFile] = []
    var isLoadingSummary: Bool = false
    var isLoadingDiff: Bool = false

    private var summaryTask: Task<Void, Never>?
    private var diffTask: Task<Void, Never>?

    var hasWorkingTreeEndpoint: Bool {
        base.isWorkingTree || target.isWorkingTree
    }

    var isSameEndpoint: Bool {
        base.id == target.id
    }

    init(repoPath: String, request: CompareRequest) {
        self.repoPath = repoPath
        self.base = request.base
        self.target = request.target
        self.mode = request.mode
    }

    func cancelTasks() {
        summaryTask?.cancel()
        diffTask?.cancel()
    }

    func setBase(_ endpoint: CompareEndpoint) {
        base = endpoint
        if endpoint.isWorkingTree {
            leftTab = .files
        }
        Task { await reloadSummary() }
    }

    func setTarget(_ endpoint: CompareEndpoint) {
        target = endpoint
        if endpoint.isWorkingTree {
            leftTab = .files
        }
        Task { await reloadSummary() }
    }

    func setMode(_ newMode: CompareDiffMode) {
        guard mode != newMode else { return }
        mode = newMode
        Task { await reloadSummary() }
    }

    func swapEndpoints() {
        let oldBase = base
        base = target
        target = oldBase
        Task { await reloadSummary() }
    }

    func reloadSummary() async {
        summaryTask?.cancel()
        diffTask?.cancel()

        guard !isSameEndpoint else {
            summary = CompareSummary(files: [], commitsAhead: [], commitsBehindCount: 0)
            filteredFiles = []
            treeRows = []
            selectedFile = nil
            selectedDiffFiles = []
            isLoadingSummary = false
            isLoadingDiff = false
            return
        }

        let path = repoPath
        let curBase = base
        let curTarget = target
        let curMode = mode
        let previousSelectedPath = selectedFile?.path

        isLoadingSummary = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingSummary = false }
            do {
                let result = try await GitService.compareSummary(
                    at: path,
                    base: curBase,
                    target: curTarget,
                    mode: curMode
                )
                guard !Task.isCancelled else { return }
                self.summary = result
                self.rebuildFileLists()

                if self.hasWorkingTreeEndpoint {
                    self.leftTab = .files
                }

                if let prev = previousSelectedPath,
                   let match = result.files.first(where: { $0.path == prev }) {
                    self.selectFile(match)
                } else if let first = result.files.first {
                    self.selectFile(first)
                } else {
                    self.selectedFile = nil
                    self.selectedDiffFiles = []
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.summary = CompareSummary(files: [], commitsAhead: [], commitsBehindCount: 0)
                self.filteredFiles = []
                self.treeRows = []
                self.selectedFile = nil
                self.selectedDiffFiles = []
            }
        }
        summaryTask = task
        await task.value
    }

    func selectFile(_ file: CompareFileStat) {
        selectedFile = file
        diffTask?.cancel()

        let path = repoPath
        let curBase = base
        let curTarget = target
        let curMode = mode
        isLoadingDiff = true
        diffTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingDiff = false }
            do {
                let diff = try await GitService.compareFileDiff(
                    at: path,
                    base: curBase,
                    target: curTarget,
                    mode: curMode,
                    filePath: file.path,
                    oldPath: file.oldPath
                )
                guard !Task.isCancelled else { return }
                self.selectedDiffFiles = diff
            } catch {
                guard !Task.isCancelled else { return }
                self.selectedDiffFiles = []
            }
        }
    }

    func toggleDirectory(_ fullPath: String) {
        if collapsedDirs.contains(fullPath) {
            collapsedDirs.remove(fullPath)
        } else {
            collapsedDirs.insert(fullPath)
        }
    }

    private func rebuildFileLists() {
        let all = summary?.files ?? []
        let trimmed = fileFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            filteredFiles = all
        } else {
            filteredFiles = all.filter {
                $0.path.lowercased().contains(trimmed)
                    || ($0.oldPath?.lowercased().contains(trimmed) ?? false)
            }
        }
        treeRows = FlatCompareTreeRow.buildAndFlatten(
            files: all,
            filterText: fileFilterText,
            collapsedDirectories: collapsedDirs
        )
    }
}

struct CompareRevisionsSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let request: CompareRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var vm: CompareRevisionsViewModel
    @State private var nestedInspector: FileInspectorRequest?

    init(model: RepositoryWorkspaceModel, request: CompareRequest) {
        self.model = model
        self.request = request
        _vm = State(initialValue: CompareRevisionsViewModel(repoPath: model.repository.path, request: request))
    }

    var body: some View {
        let accentIndex = model.repository.accentIndex
        let accent = GitXTheme.accentColor(for: accentIndex)

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(
                    symbol: "arrow.left.arrow.right",
                    accentIndex: accentIndex
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("版本对比", "Compare Revisions"))
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("\(vm.base.displayName) → \(vm.target.displayName)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if let summary = vm.summary, !vm.isSameEndpoint {
                    HStack(spacing: 6) {
                        StatusBadgePill(
                            text: lang.t("\(summary.files.count) 个文件", "\(summary.files.count) file(s)"),
                            tint: accent
                        )
                        if summary.totalAdditions > 0 {
                            StatusBadgePill(text: "+\(summary.totalAdditions)", tint: Color(hex: 0x10B981))
                        }
                        if summary.totalDeletions > 0 {
                            StatusBadgePill(text: "-\(summary.totalDeletions)", tint: Color(hex: 0xEF4444))
                        }
                        if !vm.hasWorkingTreeEndpoint && (summary.commitsAhead.count > 0 || summary.commitsBehindCount > 0) {
                            StatusBadgePill(
                                text: "↑\(summary.commitsAhead.count) ↓\(summary.commitsBehindCount)",
                                tint: Color(hex: 0x8B5CF6)
                            )
                        }
                    }
                }

                GlassCircleIconButton(
                    symbol: "xmark",
                    size: 28,
                    iconSize: 11.5,
                    help: lang.t("关闭 (Esc)", "Close (Esc)")
                ) {
                    vm.cancelTasks()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            GlassHairlineDivider()

            // Endpoint selector bar
            HStack(spacing: 10) {
                endpointPicker(
                    roleHelp: lang.t("基准版本（对比起点），点击切换", "Base revision (starting point), click to change"),
                    endpoint: vm.base,
                    tint: Color(hex: 0x8B5CF6),
                    includeWorkingTree: true
                ) { chosen in
                    vm.setBase(chosen)
                }

                GlassCircleIconButton(
                    symbol: "arrow.left.arrow.right",
                    size: 28,
                    iconSize: 11,
                    tint: accent,
                    help: lang.t("交换对比方向", "Swap Base and Target")
                ) {
                    vm.swapEndpoints()
                }

                endpointPicker(
                    roleHelp: lang.t("目标版本（对比终点），点击切换", "Target revision (ending point), click to change"),
                    endpoint: vm.target,
                    tint: accent,
                    includeWorkingTree: true
                ) { chosen in
                    vm.setTarget(chosen)
                }

                Spacer(minLength: 8)

                if !vm.hasWorkingTreeEndpoint {
                    GlassPillSegmentedControl(
                        options: CompareDiffMode.allCases,
                        selection: Binding(
                            get: { vm.mode },
                            set: { vm.setMode($0) }
                        ),
                        label: { $0.title(in: lang) },
                        size: .compact
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .help(vm.mode.shortHelp(in: lang))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // Main Split Body
            if vm.isSameEndpoint {
                VStack(spacing: 10) {
                    Image(systemName: "equal.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("两侧指向同一版本", "Both sides point to the same revision"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(lang.t("请在上方选择不同的分支、提交、标签或当前工作区进行对比", "Pick two different branches, commits, tags, or the working tree above"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(cornerRadius: 16, padding: 20)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            } else {
                GlassSplitView(
                    axis: .horizontal,
                    sizing: .fixedFirst(defaultSize: 340, maxFirst: 460),
                    minFirst: 290,
                    minSecond: 520,
                    spacing: 12,
                    accentColor: accent
                ) {
                    leftPane(accent: accent)
                } second: {
                    DiffView(
                        files: vm.selectedDiffFiles,
                        isLoading: vm.isLoadingDiff,
                        headerTitle: vm.selectedFile?.path,
                        mode: .readOnly,
                        onShowFileHistory: vm.selectedFile.map { file in
                            {
                                let rev = vm.target.isWorkingTree ? (vm.base.isWorkingTree ? nil : vm.base.ref) : vm.target.ref
                                nestedInspector = FileInspectorRequest(mode: .history, filePath: file.path, initialRevision: rev)
                            }
                        },
                        onShowBlame: vm.selectedFile.flatMap { file -> (() -> Void)? in
                            guard file.status != "D" else { return nil }
                            return {
                                let rev = vm.target.isWorkingTree ? nil : vm.target.ref
                                nestedInspector = FileInspectorRequest(mode: .blame, filePath: file.path, initialRevision: rev)
                            }
                        },
                        imageSource: vm.selectedFile.flatMap { file -> ImageDiffSource? in
                            guard ImageDiffService.isSupportedImagePath(file.path)
                                || (file.oldPath.map(ImageDiffService.isSupportedImagePath) ?? false) else {
                                return nil
                            }
                            let st = file.status.prefix(1)
                            let oldRef: ImageRevisionRef?
                            if st == "A" {
                                oldRef = nil
                            } else if vm.mode == .threeDot && !vm.base.isWorkingTree && !vm.target.isWorkingTree {
                                oldRef = .mergeBase(vm.base.ref, vm.target.ref)
                            } else {
                                oldRef = vm.base.isWorkingTree ? .workingTree : .revision(vm.base.ref)
                            }
                            let newRef: ImageRevisionRef?
                            if st == "D" {
                                newRef = nil
                            } else {
                                newRef = vm.target.isWorkingTree ? .workingTree : .revision(vm.target.ref)
                            }
                            return ImageDiffSource(
                                repoPath: vm.repoPath,
                                oldPath: file.oldPath,
                                newPath: file.path,
                                oldRef: oldRef,
                                newRef: newRef
                            )
                        }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background { GlassMenuTint().ignoresSafeArea() }
        .presentationBackground(.ultraThinMaterial)
        .frame(minWidth: 1000, idealWidth: 1180, minHeight: 640, idealHeight: 720)
        .sheet(item: $nestedInspector) { req in
            FileInspectorSheet(model: model, request: req)
        }
        .task {
            await model.loadBranchesAndMeta()
            await vm.reloadSummary()
        }
        .onDisappear {
            vm.cancelTasks()
        }
    }

    private func endpointPicker(
        roleHelp: String,
        endpoint: CompareEndpoint,
        tint: Color,
        includeWorkingTree: Bool,
        onSelect: @escaping (CompareEndpoint) -> Void
    ) -> some View {
        CompareEndpointPickerButton(
            model: model,
            roleHelp: roleHelp,
            endpoint: endpoint,
            tint: tint,
            includeWorkingTree: includeWorkingTree,
            onSelect: onSelect
        )
    }

    private func leftPane(accent: Color) -> some View {
        let filesCount = vm.summary?.files.count ?? 0
        let commitsCount = vm.summary?.commitsAhead.count ?? 0

        return VStack(spacing: 8) {
            if !vm.hasWorkingTreeEndpoint {
                GlassPillSegmentedControl(
                    options: CompareRevisionsViewModel.LeftPaneTab.allCases,
                    selection: $vm.leftTab,
                    label: { tab in
                        tab == .files
                            ? lang.t("差异文件 (\(filesCount))", "Files (\(filesCount))")
                            : lang.t("差异提交 (\(commitsCount))", "Commits (\(commitsCount))")
                    },
                    fullWidth: true,
                    size: .compact
                )
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.top, 10)
            }

            if vm.leftTab == .files || vm.hasWorkingTreeEndpoint {
                // File search & tree toggle
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        TextField(lang.t("过滤差异文件...", "Filter changed files..."), text: $vm.fileFilterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                        if !vm.fileFilterText.isEmpty {
                            Button {
                                vm.fileFilterText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .glassFieldSurface(cornerRadius: 8)

                    GlassCircleIconButton(
                        symbol: vm.useTreeView ? "list.bullet" : "folder.fill",
                        size: 26,
                        iconSize: 10.5,
                        tint: vm.useTreeView ? accent : nil,
                        help: vm.useTreeView ? lang.t("切换为平铺列表", "Flat List") : lang.t("切换为目录树", "Tree View")
                    ) {
                        vm.useTreeView.toggle()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, vm.hasWorkingTreeEndpoint ? 10 : 0)

                if vm.isLoadingSummary && vm.summary == nil {
                    ProgressView(lang.t("正在计算差异...", "Computing diff..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.filteredFiles.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal")
                            .font(.system(size: 26))
                            .foregroundStyle(Color(hex: 0x10B981).opacity(0.75))
                        Text(filesCount == 0
                             ? lang.t("两个版本之间没有代码差异", "No differences between these revisions")
                             : lang.t("没有匹配筛选条件的文件", "No files match the filter"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if vm.useTreeView {
                                ForEach(vm.treeRows) { row in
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
                                        .padding(.leading, CGFloat(row.depth * 13 + 6))
                                        .padding(.trailing, 8)
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            withAnimation(.easeOut(duration: 0.12)) {
                                                vm.toggleDirectory(row.fullPath)
                                            }
                                        }
                                    } else if let file = row.stat {
                                        compareFileRow(file, accent: accent, indent: CGFloat(row.depth * 13 + 8), showDir: false)
                                    }
                                }
                            } else {
                                ForEach(vm.filteredFiles) { file in
                                    compareFileRow(file, accent: accent, indent: 0, showDir: true)
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 10)
                    }
                }
            } else {
                // Commits ahead list
                let ahead = vm.summary?.commitsAhead ?? []
                if vm.isLoadingSummary && vm.summary == nil {
                    ProgressView(lang.t("正在读取差异提交...", "Loading commits..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if ahead.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 26))
                            .foregroundStyle(.tertiary)
                        Text(lang.t("目标版本相对基准版本没有新增提交", "No commits on target ahead of base"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(ahead) { commit in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(commit.subject)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(commit.shortHash)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(accent)
                                        Text(commit.authorName)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(DateDisplay.compactDateTimeString(from: commit.authorDate, language: lang))
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    dismiss()
                                    Task { await model.navigateToCommit(hash: commit.hash) }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
        .glassCard(cornerRadius: 16, padding: 0)
    }

    private func compareFileRow(_ file: CompareFileStat, accent: Color, indent: CGFloat, showDir: Bool) -> some View {
        let isSelected = vm.selectedFile?.id == file.id
        let statusColor: Color = {
            switch file.status {
            case "A": return Color(hex: 0x10B981)
            case "D": return Color(hex: 0xEF4444)
            case "R", "C": return Color(hex: 0x8B5CF6)
            default: return Color(hex: 0xF59E0B)
            }
        }()

        return HStack(spacing: 6) {
            Text(file.status)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(statusColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(file.fileName)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if showDir && !file.directoryPath.isEmpty {
                        Text(file.directoryPath)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                if let old = file.oldPath, old != file.path {
                    Text("← \(old)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if file.isBinary {
                Text("Bin")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
            } else {
                HStack(spacing: 4) {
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
        }
        .padding(.leading, 8 + indent)
        .padding(.trailing, 8)
        .padding(.vertical, 5.5)
        .background(
            isSelected ? accent.opacity(scheme == .dark ? 0.22 : 0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            vm.selectFile(file)
        }
        .glassActions {
            Button(lang.t("查看文件历史", "View File History"), systemImage: "clock.arrow.circlepath") {
                let rev = vm.target.isWorkingTree ? (vm.base.isWorkingTree ? nil : vm.base.ref) : vm.target.ref
                nestedInspector = FileInspectorRequest(mode: .history, filePath: file.path, initialRevision: rev)
            }
            if file.status != "D" {
                Button(lang.t("查看逐行追溯 (Blame)", "View Blame"), systemImage: "text.alignleft") {
                    let rev = vm.target.isWorkingTree ? nil : vm.target.ref
                    nestedInspector = FileInspectorRequest(mode: .blame, filePath: file.path, initialRevision: rev)
                }
            }
            Divider()
            Button(lang.t("复制相对路径", "Copy Relative Path"), systemImage: "link") {
                model.copyToClipboard(file.path, label: lang.t("已复制路径", "Copied path"))
            }
        }
    }
}

private struct CompareEndpointPickerButton: View {
    @Bindable var model: RepositoryWorkspaceModel
    let roleHelp: String
    let endpoint: CompareEndpoint
    let tint: Color
    let includeWorkingTree: Bool
    let onSelect: (CompareEndpoint) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isPresented = false
    @State private var isHovered = false
    @State private var searchText = ""
    @State private var hoveredEndpoint: String?
    @FocusState private var searching: Bool

    private func matches(_ text: String) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty || text.lowercased().contains(q)
    }

    var body: some View {
        let iconTint = Color(hex: endpoint.kind.tintHex)
        Button {
            searchText = ""
            isPresented.toggle()
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(tint)
                    .frame(width: 6.5, height: 6.5)

                Image(systemName: endpoint.kind.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(iconTint)

                Text(endpoint.displayName)
                    .font(.system(size: 12.5, weight: .semibold, design: endpoint.kind == .commit ? .monospaced : .default))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 160, idealWidth: 205, maxWidth: 280, minHeight: 32, maxHeight: 32, alignment: .leading)
            .background(
                isHovered
                    ? (scheme == .dark ? Color.white.opacity(0.13) : Color.white)
                    : GitXTheme.cardSurface(scheme: scheme),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isPresented ? tint.opacity(0.45) : GitXTheme.cardBorder(scheme: scheme),
                        lineWidth: 1
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(roleHelp)
        .onHover { isHovered = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField(lang.t("搜索分支、标签、提交...", "Search branches, tags, commits..."), text: $searchText)
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .onAppear { searching = true }
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                            searching = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(lang.t("清空搜索", "Clear search"))
                    }
                }
                .modifier(GlassMenuSearchField(focused: searching))

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        let showWorkingTree = includeWorkingTree && matches("working tree 当前工作区")
                        if showWorkingTree {
                            sectionHeader(lang.t("工作区", "Workspace"))
                            pickerRow(
                                endpoint: .workingTree(),
                                subtitle: lang.t("未提交的本地修改", "Uncommitted local changes")
                            )
                        }

                        let locals = model.localBranches.filter { matches($0.name) }
                        if !locals.isEmpty {
                            sectionHeader(lang.t("本地分支", "Local Branches"))
                            ForEach(locals) { branch in
                                pickerRow(
                                    endpoint: .branch(branch),
                                    badge: branch.isCurrent ? "HEAD" : nil
                                )
                            }
                        }

                        let remotes = model.remoteBranches.filter { matches($0.name) }
                        if !remotes.isEmpty {
                            sectionHeader(lang.t("远程分支", "Remote Branches"))
                            ForEach(remotes) { branch in
                                pickerRow(endpoint: .branch(branch))
                            }
                        }

                        let tags = model.tags.prefix(30).filter { matches($0.name) }
                        if !tags.isEmpty {
                            sectionHeader(lang.t("标签", "Tags"))
                            ForEach(Array(tags)) { tag in
                                pickerRow(endpoint: .tag(tag))
                            }
                        }

                        let commits = model.commits.prefix(25).filter { matches("\($0.shortHash) \($0.subject)") }
                        if !commits.isEmpty {
                            sectionHeader(lang.t("最近提交", "Recent Commits"))
                            ForEach(Array(commits)) { commit in
                                pickerRow(
                                    endpoint: .commit(commit),
                                    subtitle: commit.subject
                                )
                            }
                        }

                        let stashes = model.stashes.filter { matches("\($0.ref) \($0.message)") }
                        if !stashes.isEmpty {
                            sectionHeader(lang.t("贮藏", "Stashes"))
                            ForEach(stashes) { stash in
                                pickerRow(
                                    endpoint: .stash(stash),
                                    subtitle: stash.message
                                )
                            }
                        }
                        if !showWorkingTree && locals.isEmpty && remotes.isEmpty && tags.isEmpty
                            && commits.isEmpty && stashes.isEmpty {
                            Text(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? lang.t("暂无可选版本", "No revisions available")
                                 : lang.t("没有匹配的版本", "No matching revisions"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(maxHeight: 340)
            }
            .padding(10)
            .frame(width: 300)
            .glassPopoverSurface()
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func pickerRow(endpoint item: CompareEndpoint, badge: String? = nil, subtitle: String? = nil) -> some View {
        let isSelected = item.id == endpoint.id
        return Button {
            onSelect(item)
            isPresented = false
        } label: {
            HStack(spacing: 7) {
                Image(systemName: item.kind.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: item.kind.tintHex))
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(item.displayName)
                            .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: item.kind == .commit ? .monospaced : .default))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let badge {
                            StatusBadgePill(text: badge, tint: Color(hex: 0x10B981))
                        }
                    }
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isSelected {
                    GlassMenuCheckmark(tint: tint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background { GlassMenuHighlight(hovered: hoveredEndpoint == item.id, selected: isSelected, tint: tint) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { inside in
            if inside { hoveredEndpoint = item.id }
            else if hoveredEndpoint == item.id { hoveredEndpoint = nil }
        }
    }
}
