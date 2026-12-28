import AppKit
import Observation
import SwiftUI

@Observable
@MainActor
private final class FileInspectorViewModel {
    enum HistoryDetailMode: String, CaseIterable, Identifiable {
        case diff
        case source
        case diffWithWorking

        var id: String { rawValue }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .diff: return lang.t("本次差异", "Diff")
            case .source: return lang.t("完整源码", "Source")
            case .diffWithWorking: return lang.t("与当前对比", "vs Working")
            }
        }
    }

    struct BlameHistoryFrame: Hashable {
        let filePath: String
        let revision: String?
        let label: String
    }

    let repoPath: String
    let rootFilePath: String
    let initialRevision: String?

    var activeTab: FileInspectorTab

    // File History state
    var historyFilePath: String
    var historyAnchorRevision: String?
    var historySearchQuery: String = ""
    var followRenames: Bool = true
    var entries: [FileHistoryEntry] = []
    var hasMore: Bool = false
    var isLoadingHistory: Bool = false
    var selectedEntry: FileHistoryEntry?
    var detailMode: HistoryDetailMode = .diff
    var entryDiffFiles: [DiffFile] = []
    var entryContent: HistoricalFileContent?
    var entryWorkingDiff: [DiffFile] = []
    var isLoadingDetail: Bool = false
    private var historyLoadedOnce: Bool = false

    // Git Blame state
    var blameFilePath: String
    var blameRevision: String?
    var blameBackStack: [BlameHistoryFrame] = []
    var blameLines: [GitBlameLine] = []
    var isLoadingBlame: Bool = false
    var selectedBlameLine: GitBlameLine?
    var blameSearchQuery: String = "" {
        didSet { recomputeBlameMatches(autoJump: true) }
    }
    var blameMatchLineNumbers: [Int] = []
    var blameMatchCursor: Int = 0
    var scrollToLineNumber: Int?
    var scrollRequestToken: Int = 0
    private var blameLoadedOnce: Bool = false

    private var historyLoadTask: Task<Void, Never>?
    private var detailLoadTask: Task<Void, Never>?
    private var blameLoadTask: Task<Void, Never>?

    init(repoPath: String, request: FileInspectorRequest) {
        self.repoPath = repoPath
        self.rootFilePath = request.filePath
        self.initialRevision = request.initialRevision
        self.activeTab = request.mode
        self.historyFilePath = request.filePath
        self.historyAnchorRevision = request.initialRevision
        self.blameFilePath = request.filePath
        self.blameRevision = request.initialRevision
    }

    func cancelTasks() {
        historyLoadTask?.cancel()
        detailLoadTask?.cancel()
        blameLoadTask?.cancel()
    }

    func loadInitial() async {
        switch activeTab {
        case .history:
            await loadHistory(reset: true)
        case .blame:
            await loadBlame()
        }
    }

    func switchTab(_ tab: FileInspectorTab) {
        activeTab = tab
        if tab == .history && !historyLoadedOnce {
            Task { await loadHistory(reset: true) }
        } else if tab == .blame && !blameLoadedOnce {
            Task { await loadBlame() }
        }
    }

    // MARK: - History

    func loadHistory(reset: Bool = true) async {
        historyLoadTask?.cancel()
        let pageSize = 200
        let skip = reset ? 0 : entries.count
        let path = repoPath
        let targetFile = historyFilePath
        let revision = historyAnchorRevision
        let query = historySearchQuery
        let follow = followRenames

        isLoadingHistory = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingHistory = false }
            do {
                let fetched = try await GitService.fileHistory(
                    at: path,
                    filePath: targetFile,
                    revision: revision,
                    searchQuery: query,
                    followRenames: follow,
                    limit: pageSize,
                    skip: skip
                )
                guard !Task.isCancelled else { return }
                if reset {
                    self.entries = fetched
                } else {
                    let seen = Set(self.entries.map(\.id))
                    self.entries.append(contentsOf: fetched.filter { !seen.contains($0.id) })
                }
                self.hasMore = fetched.count == pageSize
                self.historyLoadedOnce = true

                if reset {
                    if let current = self.selectedEntry,
                       let match = self.entries.first(where: { $0.id == current.id }) {
                        self.selectEntry(match)
                    } else if let first = self.entries.first {
                        self.selectEntry(first)
                    } else {
                        self.selectedEntry = nil
                        self.entryDiffFiles = []
                        self.entryContent = nil
                        self.entryWorkingDiff = []
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if reset {
                    self.entries = []
                    self.selectedEntry = nil
                }
                self.hasMore = false
            }
        }
        historyLoadTask = task
        await task.value
    }

    func selectEntry(_ entry: FileHistoryEntry) {
        selectedEntry = entry
        entryDiffFiles = []
        entryContent = nil
        entryWorkingDiff = []
        loadDetailForSelectedEntry()
    }

    func setDetailMode(_ mode: HistoryDetailMode) {
        detailMode = mode
        loadDetailForSelectedEntry()
    }

    func loadDetailForSelectedEntry() {
        detailLoadTask?.cancel()
        guard let entry = selectedEntry else {
            isLoadingDetail = false
            return
        }

        let mode = detailMode
        let path = repoPath
        let commitHash = entry.commit.hash
        let entryFilePath = entry.filePath
        let previousPath = entry.previousPath
        let currentRootPath = rootFilePath

        isLoadingDetail = true
        detailLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingDetail = false }
            do {
                switch mode {
                case .diff:
                    let diff = try await GitService.commitFileDiff(
                        at: path,
                        hash: commitHash,
                        filePath: entryFilePath,
                        oldPath: previousPath
                    )
                    guard !Task.isCancelled else { return }
                    self.entryDiffFiles = diff
                case .source:
                    if entry.changeStatus == "D" {
                        self.entryContent = nil
                        return
                    }
                    let content = try await GitService.fileContent(
                        at: path,
                        revision: commitHash,
                        filePath: entryFilePath
                    )
                    guard !Task.isCancelled else { return }
                    self.entryContent = content
                case .diffWithWorking:
                    let diff = try await GitService.fileDiffBetweenRevisions(
                        at: path,
                        filePath: currentRootPath,
                        oldRevision: commitHash,
                        oldFilePath: entryFilePath,
                        newRevision: nil
                    )
                    guard !Task.isCancelled else { return }
                    self.entryWorkingDiff = diff
                }
            } catch {
                guard !Task.isCancelled else { return }
                switch mode {
                case .diff: self.entryDiffFiles = []
                case .source: self.entryContent = nil
                case .diffWithWorking: self.entryWorkingDiff = []
                }
            }
        }
    }

    func inspectHistory(at revision: String?, filePath: String) {
        historyFilePath = filePath
        historyAnchorRevision = revision
        activeTab = .history
        Task { await loadHistory(reset: true) }
    }

    // MARK: - Blame

    func loadBlame(focusLine: Int? = nil) async {
        blameLoadTask?.cancel()
        let path = repoPath
        let targetFile = blameFilePath
        let revision = blameRevision

        isLoadingBlame = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingBlame = false }
            do {
                let lines = try await GitService.fileBlame(
                    at: path,
                    filePath: targetFile,
                    revision: revision
                )
                guard !Task.isCancelled else { return }
                self.blameLines = lines
                self.blameLoadedOnce = true
                if let focusLine, let found = lines.first(where: { $0.finalLineNumber == focusLine }) {
                    self.selectedBlameLine = found
                    self.scrollToLineNumber = focusLine
                    self.scrollRequestToken += 1
                } else {
                    self.selectedBlameLine = nil
                }
                self.recomputeBlameMatches(autoJump: false)
            } catch {
                guard !Task.isCancelled else { return }
                self.blameLines = []
                self.selectedBlameLine = nil
            }
        }
        blameLoadTask = task
        await task.value
    }

    func jumpToBlame(filePath: String, revision: String?, pushCurrent: Bool, label: String? = nil, focusLine: Int? = nil) {
        if pushCurrent {
            let currentLabel = blameRevision.map { String($0.prefix(7)) } ?? L10n.t("工作区", "Working Tree")
            blameBackStack.append(BlameHistoryFrame(
                filePath: blameFilePath,
                revision: blameRevision,
                label: label ?? currentLabel
            ))
        } else {
            blameBackStack.removeAll()
        }
        blameFilePath = filePath
        blameRevision = revision
        activeTab = .blame
        Task { await loadBlame(focusLine: focusLine) }
    }

    func blamePreviousRevision(for line: GitBlameLine) {
        guard let prevHash = line.previousCommitHash else { return }
        let prevPath = line.previousFilePath ?? line.filePathAtCommit
        let currentLabel = blameRevision.map { String($0.prefix(7)) } ?? L10n.t("工作区", "Working Tree")
        blameBackStack.append(BlameHistoryFrame(
            filePath: blameFilePath,
            revision: blameRevision,
            label: currentLabel
        ))
        blameFilePath = prevPath
        blameRevision = prevHash
        Task { await loadBlame(focusLine: line.originalLineNumber) }
    }

    func popBlameBack() {
        guard let previous = blameBackStack.popLast() else { return }
        blameFilePath = previous.filePath
        blameRevision = previous.revision
        Task { await loadBlame() }
    }

    private func recomputeBlameMatches(autoJump: Bool) {
        let trimmed = blameSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            blameMatchLineNumbers = []
            blameMatchCursor = 0
            return
        }
        let matches = blameLines.compactMap { line -> Int? in
            if line.content.lowercased().contains(trimmed)
                || line.authorName.lowercased().contains(trimmed)
                || line.summary.lowercased().contains(trimmed)
                || line.shortHash.lowercased().contains(trimmed) {
                return line.finalLineNumber
            }
            return nil
        }
        blameMatchLineNumbers = matches
        blameMatchCursor = 0
        if autoJump, let first = matches.first {
            scrollToLineNumber = first
            scrollRequestToken += 1
        }
    }

    func jumpBlameMatch(delta: Int) {
        guard !blameMatchLineNumbers.isEmpty else { return }
        let count = blameMatchLineNumbers.count
        blameMatchCursor = (blameMatchCursor + delta + count) % count
        scrollToLineNumber = blameMatchLineNumbers[blameMatchCursor]
        scrollRequestToken += 1
    }
}

struct FileInspectorSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let request: FileInspectorRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var vm: FileInspectorViewModel
    @State private var confirmRestoreDialog: GlassConfirmDialogData?

    init(model: RepositoryWorkspaceModel, request: FileInspectorRequest) {
        self.model = model
        self.request = request
        _vm = State(initialValue: FileInspectorViewModel(repoPath: model.repository.path, request: request))
    }

    private var activeDisplayPath: String {
        vm.activeTab == .blame ? vm.blameFilePath : vm.historyFilePath
    }

    private var activeDisplayFileName: String {
        (activeDisplayPath as NSString).lastPathComponent
    }

    private var activeVersionBadge: String {
        if vm.activeTab == .blame {
            return vm.blameRevision.map { String($0.prefix(7)) } ?? lang.t("工作区", "Working Tree")
        }
        return vm.historyAnchorRevision.map { String($0.prefix(7)) } ?? lang.t("HEAD 历史", "HEAD History")
    }

    var body: some View {
        let accentIndex = model.repository.accentIndex
        let accent = GitXTheme.accentColor(for: accentIndex)

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(
                    symbol: vm.activeTab == .history ? "clock.arrow.circlepath" : "text.alignleft",
                    accentIndex: accentIndex
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(activeDisplayFileName)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        StatusBadgePill(text: activeVersionBadge, tint: accent)
                    }
                    Text(activeDisplayPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                GlassPillSegmentedControl(
                    options: FileInspectorTab.allCases,
                    selection: Binding(
                        get: { vm.activeTab },
                        set: { vm.switchTab($0) }
                    ),
                    label: { $0.title(in: lang) },
                    icon: { $0 == .history ? "clock.arrow.circlepath" : "text.alignleft" }
                )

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

            // Body
            Group {
                switch vm.activeTab {
                case .history:
                    historyBody(accent: accent)
                case .blame:
                    blameBody(accent: accent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { GlassMenuTint().ignoresSafeArea() }
        .presentationBackground(.ultraThinMaterial)
        .frame(minWidth: 960, idealWidth: 1120, minHeight: 620, idealHeight: 700)
        .sheet(item: $confirmRestoreDialog) { data in
            GlassConfirmSheet(data: data)
        }
        .task {
            await vm.loadInitial()
        }
        .onDisappear {
            vm.cancelTasks()
        }
    }

    // MARK: - History Tab

    private func historyBody(accent: Color) -> some View {
        VStack(spacing: 10) {
            // Toolbar
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField(lang.t("按提交说明过滤历史...", "Filter history by commit message..."), text: $vm.historySearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(minWidth: 180, maxWidth: 280)
                        .onSubmit {
                            Task { await vm.loadHistory(reset: true) }
                        }
                    if !vm.historySearchQuery.isEmpty {
                        Button {
                            vm.historySearchQuery = ""
                            Task { await vm.loadHistory(reset: true) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(GitXTheme.cardSurface(scheme: scheme), in: Capsule())
                .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }

                GlassFilterTogglePill(
                    title: lang.t("跟踪重命名", "Follow Renames"),
                    icon: "arrow.triangle.swap",
                    isOn: $vm.followRenames,
                    tint: accent,
                    size: .compact
                )
                .onChange(of: vm.followRenames) { _, _ in
                    Task { await vm.loadHistory(reset: true) }
                }

                if vm.historyAnchorRevision != nil {
                    Button {
                        vm.historyFilePath = request.filePath
                        vm.historyAnchorRevision = nil
                        Task { await vm.loadHistory(reset: true) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text(lang.t("回到 HEAD", "Back to HEAD"))
                        }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: accent, size: .compact))
                }

                Spacer()

                StatusBadgePill(
                    text: lang.t("\(vm.entries.count) 条提交", "\(vm.entries.count) commit(s)"),
                    tint: accent
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            GlassSplitView(
                axis: .horizontal,
                sizing: .fixedFirst(defaultSize: 330, maxFirst: 440),
                minFirst: 280,
                minSecond: 520,
                spacing: 12,
                accentColor: accent
            ) {
                // Left: Commit history list
                VStack(spacing: 0) {
                    if vm.isLoadingHistory && vm.entries.isEmpty {
                        ProgressView(lang.t("正在加载文件历史...", "Loading file history..."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if vm.entries.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 26))
                                .foregroundStyle(.tertiary)
                            Text(lang.t("没有找到该文件的提交历史", "No commit history found for this file"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(vm.entries) { entry in
                                    historyEntryRow(entry, accent: accent)
                                }
                                if vm.hasMore {
                                    Button {
                                        Task { await vm.loadHistory(reset: false) }
                                    } label: {
                                        HStack(spacing: 6) {
                                            if vm.isLoadingHistory {
                                                ProgressView().controlSize(.mini)
                                            }
                                            Text(lang.t("加载更多记录...", "Load More Entries..."))
                                                .font(.system(size: 11.5, weight: .semibold))
                                        }
                                        .padding(.vertical, 8)
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(accent)
                                }
                            }
                            .padding(8)
                        }
                    }
                }
                .glassCard(cornerRadius: 16, padding: 0)
            } second: {
                // Right: Selected commit detail
                VStack(spacing: 10) {
                    if let entry = vm.selectedEntry {
                        HStack(spacing: 8) {
                            GlassPillSegmentedControl(
                                options: FileInspectorViewModel.HistoryDetailMode.allCases,
                                selection: Binding(
                                    get: { vm.detailMode },
                                    set: { vm.setDetailMode($0) }
                                ),
                                label: { $0.title(in: lang) },
                                size: .compact
                            )
                            .fixedSize(horizontal: true, vertical: false)

                            Spacer(minLength: 8)

                            Button {
                                vm.jumpToBlame(
                                    filePath: entry.filePath,
                                    revision: entry.commit.hash,
                                    pushCurrent: false
                                )
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "text.alignleft")
                                        .font(.system(size: 10))
                                    Text(lang.t("Blame", "Blame"))
                                }
                            }
                            .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                            .fixedSize()
                            .disabled(entry.changeStatus == "D")
                            .help(lang.t("Blame 此版本", "Blame this revision"))

                            GlassCircleIconButton(
                                symbol: "doc.on.doc",
                                size: 26,
                                iconSize: 11,
                                help: lang.t("复制此版本源码", "Copy file content")
                            ) {
                                Task {
                                    do {
                                        let content = try await GitService.fileContent(
                                            at: model.repository.path,
                                            revision: entry.commit.hash,
                                            filePath: entry.filePath
                                        )
                                        if content.isBinary {
                                            model.copyToClipboard(entry.commit.hash, label: lang.t("二进制文件，已复制 Commit Hash", "Binary file; copied commit hash"))
                                        } else {
                                            model.copyToClipboard(content.text, label: lang.t("已复制此版本源码", "Copied file content"))
                                        }
                                    } catch {
                                        model.copyToClipboard(entry.commit.hash, label: lang.t("读取失败，已复制 Hash", "Read failed; copied hash"))
                                    }
                                }
                            }
                            .disabled(entry.changeStatus == "D")
                            .opacity(entry.changeStatus == "D" ? 0.45 : 1)

                            GlassCircleIconButton(
                                symbol: "square.and.arrow.down",
                                size: 26,
                                iconSize: 11,
                                help: lang.t("导出到本地...", "Export...")
                            ) {
                                Task {
                                    await model.exportHistoricalFile(
                                        revision: entry.commit.hash,
                                        filePath: entry.filePath
                                    )
                                }
                            }
                            .disabled(entry.changeStatus == "D")
                            .opacity(entry.changeStatus == "D" ? 0.45 : 1)

                            Button {
                                requestRestore(
                                    filePath: entry.filePath,
                                    revision: entry.commit.hash,
                                    shortHash: entry.commit.shortHash,
                                    targetPath: vm.rootFilePath
                                )
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 10))
                                    Text(lang.t("恢复此版本", "Restore"))
                                }
                            }
                            .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0xF59E0B), size: .compact))
                            .fixedSize()
                            .disabled(entry.changeStatus == "D")

                            GlassCircleIconButton(
                                symbol: "arrow.up.right.square",
                                size: 26,
                                iconSize: 11,
                                help: lang.t("在提交历史中定位", "Show in Commit History")
                            ) {
                                Task { await model.navigateToCommit(hash: entry.commit.hash) }
                            }
                        }

                        Group {
                            switch vm.detailMode {
                            case .diff:
                                DiffView(
                                    files: vm.entryDiffFiles,
                                    isLoading: vm.isLoadingDetail,
                                    headerTitle: "\(entry.commit.shortHash) · \(entry.filePath)",
                                    mode: .readOnly,
                                    imageSource: ImageDiffSource.forCommitFile(
                                        repoPath: model.repository.path,
                                        commitHash: entry.commit.hash,
                                        filePath: entry.filePath,
                                        oldPath: entry.previousPath,
                                        status: entry.changeStatus
                                    )
                                )
                            case .source:
                                if entry.changeStatus == "D" {
                                    VStack(spacing: 8) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 26))
                                            .foregroundStyle(.tertiary)
                                        Text(lang.t("此提交已删除该文件", "File was deleted in this commit"))
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .glassCard(cornerRadius: 16, padding: 0)
                                } else {
                                    HistoricalCodeView(
                                        content: vm.entryContent,
                                        isLoading: vm.isLoadingDetail
                                    )
                                    .glassCard(cornerRadius: 16, padding: 0)
                                }
                            case .diffWithWorking:
                                DiffView(
                                    files: vm.entryWorkingDiff,
                                    isLoading: vm.isLoadingDetail,
                                    headerTitle: lang.t(
                                        "\(entry.commit.shortHash) → 当前工作区 · \(vm.rootFilePath)",
                                        "\(entry.commit.shortHash) → Working Tree · \(vm.rootFilePath)"
                                    ),
                                    mode: .readOnly,
                                    imageSource: ImageDiffService.isSupportedImagePath(vm.rootFilePath)
                                        ? ImageDiffSource(
                                            repoPath: model.repository.path,
                                            oldPath: entry.filePath,
                                            newPath: vm.rootFilePath,
                                            oldRef: entry.changeStatus == "D" ? nil : .revision(entry.commit.hash),
                                            newRef: .workingTree
                                        )
                                        : nil
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 28))
                                .foregroundStyle(.tertiary)
                            Text(lang.t("在左侧选择一条提交记录", "Select a commit on the left"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .glassCard(cornerRadius: 16, padding: 0)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func historyEntryRow(_ entry: FileHistoryEntry, accent: Color) -> some View {
        let isSelected = vm.selectedEntry?.id == entry.id
        let statusColor: Color = {
            switch entry.changeStatus {
            case "A": return Color(hex: 0x10B981)
            case "D": return Color(hex: 0xEF4444)
            case "R", "C": return Color(hex: 0x8B5CF6)
            default: return Color(hex: 0xF59E0B)
            }
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(entry.changeStatus)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(statusColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(entry.commit.subject)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)
            }

            if let prev = entry.previousPath, prev != entry.filePath {
                Text("\(prev) → \(entry.filePath)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color(hex: 0x8B5CF6))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 6) {
                Text(entry.commit.shortHash)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(accent)
                Text(entry.commit.authorName)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(DateDisplay.compactDateTimeString(from: entry.commit.authorDate, language: lang))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? accent.opacity(scheme == .dark ? 0.22 : 0.13) : Color.clear)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(accent.opacity(0.32), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            vm.selectEntry(entry)
        }
    }

    // MARK: - Blame Tab

    private func blameBody(accent: Color) -> some View {
        VStack(spacing: 10) {
            // Toolbar
            HStack(spacing: 10) {
                if !vm.blameBackStack.isEmpty {
                    Button {
                        vm.popBlameBack()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                            Text(lang.t("返回上一版本", "Back"))
                        }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                }

                if vm.blameRevision != nil {
                    Button {
                        vm.jumpToBlame(filePath: request.filePath, revision: nil, pushCurrent: false)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10))
                            Text(lang.t("切到工作区", "Working Tree"))
                        }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: accent, size: .compact))
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField(lang.t("搜索代码、作者或提交说明...", "Search code, author, or summary..."), text: $vm.blameSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(minWidth: 190, maxWidth: 300)
                        .onSubmit {
                            vm.jumpBlameMatch(delta: 1)
                        }
                    if !vm.blameSearchQuery.isEmpty {
                        if !vm.blameMatchLineNumbers.isEmpty {
                            Text("\(vm.blameMatchCursor + 1)/\(vm.blameMatchLineNumbers.count)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Button { vm.jumpBlameMatch(delta: -1) } label: {
                                Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            Button { vm.jumpBlameMatch(delta: 1) } label: {
                                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            vm.blameSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(GitXTheme.cardSurface(scheme: scheme), in: Capsule())
                .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }

                Spacer()

                StatusBadgePill(
                    text: lang.t("\(vm.blameLines.count) 行", "\(vm.blameLines.count) line(s)"),
                    tint: accent
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            // Main Blame table
            Group {
                if vm.isLoadingBlame {
                    ProgressView(lang.t("正在生成逐行追溯 (git blame)...", "Loading git blame..."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.blameLines.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                        Text(lang.t("没有可追溯的内容（可能是空文件或二进制文件）", "No blame data available (file may be empty or binary)"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    BlameTableView(
                        lines: vm.blameLines,
                        selectedLineNumber: vm.selectedBlameLine?.finalLineNumber,
                        highlightedCommitHash: vm.selectedBlameLine?.commitHash,
                        searchQuery: vm.blameSearchQuery,
                        scrollToLineNumber: vm.scrollToLineNumber,
                        scrollRequestToken: vm.scrollRequestToken,
                        isDark: scheme == .dark,
                        accentColor: NSColor(accent),
                        language: lang,
                        onSelectLine: { line in
                            vm.selectedBlameLine = line
                        },
                        onNavigateCommit: { hash in
                            Task { await model.navigateToCommit(hash: hash) }
                        },
                        onBlamePrevious: { line in
                            vm.blamePreviousRevision(for: line)
                        },
                        onCopyHash: { hash in
                            model.copyToClipboard(hash, label: lang.t("已复制 \(hash.prefix(7))", "Copied \(hash.prefix(7))"))
                        }
                    )
                }
            }
            .glassCard(cornerRadius: 16, padding: 0)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom selected line detail bar
            if let line = vm.selectedBlameLine {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(line.shortHash)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(line.isUncommitted ? Color(hex: 0xD97706) : accent)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(
                                    (line.isUncommitted ? Color(hex: 0xF59E0B) : accent).opacity(0.14),
                                    in: Capsule()
                                )
                            Text(line.summary)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            Text(lang.t("第 \(line.finalLineNumber) 行", "Line \(line.finalLineNumber)"))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(line.authorEmail.isEmpty ? line.authorName : "\(line.authorName) <\(line.authorEmail)>")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !line.isUncommitted {
                                Text(DateDisplay.compactDateTimeString(from: line.authorDate, language: lang))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                            if line.filePathAtCommit != vm.blameFilePath {
                                Text(lang.t("原路径：\(line.filePathAtCommit)", "Original: \(line.filePathAtCommit)"))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Color(hex: 0x8B5CF6))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if !line.isUncommitted {
                        Button(lang.t("复制 Hash", "Copy Hash")) {
                            model.copyToClipboard(line.commitHash, label: lang.t("已复制 \(line.shortHash)", "Copied \(line.shortHash)"))
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                        Button(lang.t("查看此版本历史", "File History")) {
                            vm.inspectHistory(at: line.commitHash, filePath: line.filePathAtCommit)
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                        if line.previousCommitHash != nil {
                            Button(lang.t("追溯前一次修改", "Blame Previous")) {
                                vm.blamePreviousRevision(for: line)
                            }
                            .buttonStyle(GlassSecondaryButtonStyle(tint: accent, size: .compact))
                        }

                        Button(lang.t("定位提交", "Show Commit")) {
                            Task { await model.navigateToCommit(hash: line.commitHash) }
                        }
                        .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .compact))
                    }
                }
                .glassCard(cornerRadius: 14, padding: 12)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            } else {
                HStack {
                    Text(lang.t("点击任意代码行以高亮同一提交，并查看提交详情或追溯前一次修改", "Click any line to highlight its commit, inspect details, or blame the previous revision"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
        }
    }

    private func requestRestore(filePath: String, revision: String, shortHash: String, targetPath: String) {
        let displayTarget = targetPath
        let isRenamed = targetPath != filePath
        let message = isRenamed
            ? lang.t(
                "将提交 \(shortHash) 中的「\(filePath)」内容恢复并写入工作区「\(displayTarget)」，当前未提交修改会被覆盖（暂存区不受影响）。",
                "Restore \"\(filePath)\" from commit \(shortHash) into working tree path \"\(displayTarget)\". Uncommitted working tree changes will be overwritten (index is preserved)."
            )
            : lang.t(
                "将工作区文件「\(displayTarget)」还原为提交 \(shortHash) 的版本，当前未提交修改会被覆盖（暂存区不受影响）。",
                "Restore working tree file \"\(displayTarget)\" to commit \(shortHash). Uncommitted working tree changes will be overwritten (index is preserved)."
            )
        confirmRestoreDialog = GlassConfirmDialogData(
            title: lang.t("恢复文件到历史版本", "Restore File to Historical Version"),
            subtitle: "\(shortHash) · \((displayTarget as NSString).lastPathComponent)",
            message: message,
            confirmTitle: lang.t("确认恢复", "Restore"),
            symbol: "arrow.uturn.backward.circle.fill",
            accentIndex: 0,
            isDestructive: true
        ) {
            Task {
                await model.restoreFileFromCommit(
                    filePath: filePath,
                    fromRevision: revision,
                    targetPath: targetPath
                )
            }
        }
    }
}
