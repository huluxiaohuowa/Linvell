import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

enum WorkspaceTab: String, CaseIterable, Identifiable, Sendable {
    case changes = "文件状态"
    case history = "提交历史"
    case branches = "分支贮藏"
    case stats = "仓库统计"

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .changes: return lang.t("文件状态", "Changes")
        case .history: return lang.t("提交历史", "History")
        case .branches: return lang.t("分支贮藏", "Branches")
        case .stats: return lang.t("仓库统计", "Stats")
        }
    }

    var icon: String {
        switch self {
        case .changes: return "doc.badge.plus"
        case .history: return "clock.arrow.circlepath"
        case .branches: return "arrow.triangle.branch"
        case .stats: return "chart.bar.xaxis"
        }
    }
}

enum BranchesSubTab: String, CaseIterable, Identifiable, Sendable {
    case branches = "分支"
    case stashes = "贮藏"
    case tags = "标签"
    case worktrees = "工作树"
    case remotes = "远端"

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .branches: return lang.t("分支", "Branches")
        case .stashes: return lang.t("贮藏", "Stashes")
        case .tags: return lang.t("标签", "Tags")
        case .worktrees: return lang.t("工作树", "Worktrees")
        case .remotes: return lang.t("远端", "Remotes")
        }
    }
}

struct FlatFileTreeRow: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let fullPath: String
    let collapseKey: String
    let depth: Int
    let isDirectory: Bool
    let isCollapsed: Bool
    let descendantFilePaths: [String]
    let change: GitFileChange?

    static func flatten(
        changes: [GitFileChange],
        staged: Bool,
        collapsedDirectories: Set<String> = [],
        scopeKey: String = ""
    ) -> [FlatFileTreeRow] {
        let tree = FileTreeNode.buildTree(from: changes, staged: staged)
        var result: [FlatFileTreeRow] = []
        result.reserveCapacity(changes.count + 8)

        func collectDescendants(_ node: FileTreeNode) -> [String] {
            if !node.isDirectory {
                return node.change.map { [$0.path] } ?? []
            }
            var paths: [String] = []
            for child in node.children {
                paths.append(contentsOf: collectDescendants(child))
            }
            return paths
        }

        func walk(_ nodes: [FileTreeNode], depth: Int) {
            for node in nodes {
                let collapseKey = scopeKey.isEmpty ? node.fullPath : "\(scopeKey)::\(node.fullPath)"
                let isCollapsed = node.isDirectory && collapsedDirectories.contains(collapseKey)
                let descendants = node.isDirectory ? collectDescendants(node) : (node.change.map { [$0.path] } ?? [])
                result.append(FlatFileTreeRow(
                    id: node.id,
                    name: node.name,
                    fullPath: node.fullPath,
                    collapseKey: collapseKey,
                    depth: depth,
                    isDirectory: node.isDirectory,
                    isCollapsed: isCollapsed,
                    descendantFilePaths: descendants,
                    change: node.change
                ))
                if node.isDirectory && !isCollapsed && !node.children.isEmpty {
                    walk(node.children, depth: depth + 1)
                }
            }
        }
        walk(tree, depth: 0)
        return result
    }
}

enum HistoryDetailPlaceholder {
    case loading, noResults, noSelection
}

struct HistoryJump: Equatable {
    let id = UUID()
    let hash: String
}

struct HistoryPaneLayout: Equatable, Codable, Sendable {
    static let maxFileListWidth: CGFloat = 520
    var focus: GlassSplitFocus = .both
    var graphFraction: CGFloat?
    var fileListWidth: CGFloat?
    // Shared by the changes and history tabs of this repository.
    var refDrawerWidth: CGFloat?
}

@Observable
@MainActor
final class RepositoryWorkspaceModel {
    var repository: SavedRepository

    var selectedTab: WorkspaceTab = .history
    var branchesSubTab: BranchesSubTab = .branches
    var statusSummary: RepositoryStatusSummary = .init()
    var isBusy: Bool = false
    var busyMessage: String = ""
    var errorMessage: String?

    // Changes & Diff (cached derived lists so typing in composer doesn't re-filter or rebuild trees)
    var changes: [GitFileChange] = [] {
        didSet { rebuildFilteredFileLists() }
    }
    var fileFilterText: String = "" {
        didSet { rebuildFilteredFileLists() }
    }
    var useTreeView: Bool {
        appStore?.settings.useChangesTreeView ?? false
    }
    var collapsedTreeDirectories: Set<String> = [] {
        didSet { rebuildTreeLists() }
    }
    private(set) var stagedFiles: [GitFileChange] = []
    private(set) var unstagedFiles: [GitFileChange] = []
    private(set) var stagedTreeRows: [FlatFileTreeRow] = []
    private(set) var unstagedTreeRows: [FlatFileTreeRow] = []
    private(set) var allStagedTreeRows: [FlatFileTreeRow] = []
    private(set) var allUnstagedTreeRows: [FlatFileTreeRow] = []
    private(set) var hasStagedChanges: Bool = false

    // Changelists (file-level IDEA-style grouping)
    var changeListState: RepoChangeListState = .initialDefault()
    private(set) var changeListSections: [ChangeListSection] = []
    private(set) var allUnversionedFiles: [GitFileChange] = []
    private(set) var unversionedFiles: [GitFileChange] = []
    private(set) var unversionedTreeRows: [FlatFileTreeRow] = []
    private(set) var allUnversionedTreeRows: [FlatFileTreeRow] = []
    var isUnversionedCollapsed: Bool = false
    var selectedCommitPaths: Set<String> = []
    private var manuallyUncheckedPaths: Set<String> = []
    private var knownActiveChangePaths: Set<String> = []

    var selectedFile: GitFileChange?
    var selectedFileIsStaged: Bool = false
    var activeDiffFiles: [DiffFile] = []
    var isLoadingDiff: Bool = false

    // Conflict Resolution & In-Progress Operation
    var operationInProgress: GitOperationInProgress? = nil
    var activeConflictFile: ParsedConflictFile? = nil
    var isLoadingConflict: Bool = false

    var conflictedFiles: [GitFileChange] { changes.filter(\.isConflicted) }
    var hasConflicts: Bool { !conflictedFiles.isEmpty }
    var hasActiveOperationOrConflicts: Bool { operationInProgress != nil || hasConflicts }

    // Commit Composer
    var commitSummary: String = ""
    var commitBody: String = ""
    var commitComposerFocusToken: Int = 0
    var isAmend: Bool = false
    var pushAfterCommit: Bool = false
    var isGeneratingAI: Bool = false
    private var draftMessagesByChangeList: [UUID: (summary: String, body: String)] = [:]
    private var activeDraftChangeListId: UUID? = nil

    // History & Graph
    var historyLayout: HistoryPaneLayout {
        didSet {
            if historyLayout != oldValue {
                appStore?.saveHistoryLayout(historyLayout, for: repository.id)
            }
        }
    }
    var historyDetailPlaceholder: HistoryDetailPlaceholder? {
        guard !isSelectingUncommittedInHistory, !isComparingTwoCommits, selectedCommit == nil else { return nil }
        if isLoadingHistory { return .loading }
        return graphRows.isEmpty ? .noResults : .noSelection
    }

    private(set) var historyJump: HistoryJump?
    private var navigationID: UUID?

    // A revision reached through Blame may be filtered out or beyond the loaded page.
    // Keep it separate from the graph so its edges and pagination stay accurate.
    var locatedCommitOutsideGraph: GitCommit? {
        guard let historyJump, let selectedCommit, historyJump.hash == selectedCommit.hash,
              !graphRows.contains(where: { $0.id == historyJump.hash }) else { return nil }
        return selectedCommit
    }

    var commits: [GitCommit] = []
    var graphRows: [CommitGraphRow] = []
    var maxLanesOverall: Int = 2
    private var commitRelativeDates: [String: String] = [:]
    private var commitRelativeDatesLanguage: AppLanguage = L10n.current
    var historyAllBranches: Bool = true
    var historyIncludeRemotes: Bool = true
    var historyTopoOrder: Bool = true
    var historySearchQuery: String = ""
    var isSelectingUncommittedInHistory: Bool = false
    var selectedCommit: GitCommit?
    var selectedCommitFiles: [CommitFileStat] = []
    var selectedCommitFilePath: String?
    var selectedCommitDiffFiles: [DiffFile] = []
    var commitDetailFilesTab: CommitDetailFilesTab = .changedFiles
    var commitTreeEntries: [GitTreeEntry] = []
    var commitTreeFilterText: String = "" {
        didSet { rebuildCommitTreeRows() }
    }
    var collapsedCommitTreeDirs: Set<String> = [] {
        didSet { rebuildCommitTreeRows() }
    }
    private(set) var commitTreeRows: [FlatHistoricalTreeRow] = []
    var isLoadingCommitTree: Bool = false
    var selectedTreeFileEntry: GitTreeEntry? = nil
    var selectedTreePreviewMode: HistoricalFilePreviewMode = .source
    var selectedTreeFileContent: HistoricalFileContent? = nil
    var selectedTreeFileDiff: [DiffFile] = []
    var isLoadingTreeFilePreview: Bool = false
    var isLoadingHistory: Bool = false
    var hasMoreCommits: Bool = true
    private var historyLoadedOnce: Bool = false
    private var hasLoadedInitial: Bool = false
    private var loadedCommitTreeHash: String? = nil

    // Branches / Stashes / Tags / Worktrees / Remotes
    var branches: [GitBranch] = []
    var tags: [GitTag] = []
    var stashes: [GitStash] = []
    var remotes: [GitRemote] = []
    var worktrees: [GitWorktree] = []
    var selectedStash: GitStash?
    var selectedStashDiffFiles: [DiffFile] = []
    private var metaLoadedOnce: Bool = false

    // Single-repo Stats
    var repoStats: StatsSnapshot?
    var isLoadingStats: Bool = false

    // Sheets
    var pendingPush: BranchPush?
    var showCreateBranchSheet: Bool = false
    private(set) var branchCreationSource: BranchCreationSource = .current
    var showSaveStashSheet: Bool = false
    var showCreateTagSheet: Bool = false
    var tagTargetHash: String?
    var showRepoSettingsSheet: Bool = false
    var showCreateChangeListSheet: Bool = false
    var editingChangeList: ChangeList? = nil
    var moveAfterCreatePaths: [String] = []
    var showCreateWorktreeSheet: Bool = false
    var worktreeStartPoint: String? = nil
    var worktreePresetBranch: GitBranch? = nil
    var pendingRemoveWorktree: GitWorktree? = nil
    var pendingLockWorktree: GitWorktree? = nil
    var activeFileInspector: FileInspectorRequest? = nil
    var activeCompareRequest: CompareRequest? = nil
    var pinnedCompareBase: CompareEndpoint? = nil
    var showReflogSheet: Bool = false
    var activeInteractiveRebaseRequest: InteractiveRebaseRequest? = nil

    // Inline two-commit comparison in HistoryView
    var comparedCommitBase: GitCommit? = nil
    var comparedCommitTarget: GitCommit? = nil
    var inlineCompareSummary: CompareSummary? = nil
    var inlineCompareFilterText: String = ""
    var inlineCompareSelectedFile: CompareFileStat? = nil
    var inlineCompareDiffFiles: [DiffFile] = []
    var isLoadingInlineCompare: Bool = false
    var isLoadingInlineCompareDiff: Bool = false

    var isComparingTwoCommits: Bool {
        comparedCommitBase != nil && comparedCommitTarget != nil
    }

    var currentWorktree: GitWorktree? { worktrees.first(where: \.isCurrent) }
    var mainWorktree: GitWorktree? { worktrees.first(where: \.isMain) }
    var isLinkedWorktree: Bool { currentWorktree.map { !$0.isMain } ?? repository.isLinkedWorktree }
    var prunableWorktreesCount: Int { worktrees.filter(\.isPrunable).count }
    var worktreeByBranch: [String: GitWorktree] {
        var map: [String: GitWorktree] = [:]
        for wt in worktrees {
            if let branch = wt.branch, !branch.isEmpty, map[branch] == nil {
                map[branch] = wt
            }
        }
        return map
    }

    private var sshRefresh: Task<Void,Never>?
    private var watcher: DirectoryWatcher?
    private weak var appStore: AppStore?
    private var diffLoadTask: Task<Void, Never>?
    private var conflictLoadTask: Task<Void, Never>?
    private var commitSelectTask: Task<Void, Never>?
    private var commitFileDiffTask: Task<Void, Never>?
    private var commitTreeLoadTask: Task<Void, Never>?
    private var treeFilePreviewTask: Task<Void, Never>?
    private var inlineCompareTask: Task<Void, Never>?
    private var inlineCompareDiffTask: Task<Void, Never>?
    private var worktreeStatusTask: Task<Void, Never>?
    private var lastKnownRefsFingerprint: String?
    private var lastAutoSyncAt: Date = .distantPast
    private var pendingWatcherKinds: DirectoryChangeKind = []
    private var isAutoSyncing: Bool = false

    init(repository: SavedRepository, appStore: AppStore) {
        self.repository = repository
        self.historyLayout = appStore.loadHistoryLayout(for: repository.id)
        self.appStore = appStore
        self.changeListState = appStore.loadChangeListState(for: repository.id)
        if let existing = appStore.statusSummaries[repository.id] {
            self.statusSummary = existing
        }
    }

    func startWatchingIfNeeded() {
        guard appStore?.settings.autoRefreshEnabled == true else { return }
        guard watcher == nil, GitService.isGitRepository(at: repository.path) else { return }
        if SSHGitRoute.matches(repository.path) {
            guard sshRefresh == nil else { return }
            sshRefresh = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(6)) } catch { return }
                    guard let self else { return }
                    if self.appStore?.activeSession.selectedDestination == .repository(self.repository.id) {
                        await self.syncIfStale()
                    }
                }
            }
            return
        }
        let gitDirPath = GitService.resolveGitDirectory(at: repository.path)
        let gitCommonDirPath = GitService.resolveGitCommonDirectory(at: repository.path)
        watcher = DirectoryWatcher(
            path: repository.path,
            gitDirPath: gitDirPath,
            gitCommonDirPath: gitCommonDirPath
        ) { [weak self] kinds in
            Task { @MainActor [weak self] in
                await self?.handleWatcherEvent(kinds)
            }
        }
    }

    private func handleWatcherEvent(_ kinds: DirectoryChangeKind) async {
        pendingWatcherKinds.formUnion(kinds)
        guard !isBusy, !isAutoSyncing else { return }
        await drainPendingWatcherEvents()
    }

    private func drainPendingWatcherEvents() async {
        guard !isBusy, !isAutoSyncing, !pendingWatcherKinds.isEmpty else { return }
        isAutoSyncing = true
        defer { isAutoSyncing = false }

        while !pendingWatcherKinds.isEmpty && !isBusy {
            let kinds = pendingWatcherKinds
            pendingWatcherKinds = []
            await performExternalSync(includeGitMetadata: kinds.contains(.gitMetadata))
        }
    }

    /// Lightweight freshness check used when returning to the app or switching back to an open tab.
    func syncIfStale(force: Bool = false, cooldown: TimeInterval = 1.5) async {
        guard hasLoadedInitial, !isBusy, !isAutoSyncing else { return }
        if !force && Date().timeIntervalSince(lastAutoSyncAt) < cooldown {
            return
        }
        isAutoSyncing = true
        defer { isAutoSyncing = false }

        await performExternalSync(includeGitMetadata: true)

        if selectedTab == .history && !commits.isEmpty {
            rebuildLocalizedRelativeDates(for: L10n.current)
        }

        if !pendingWatcherKinds.isEmpty && !isBusy {
            let remaining = pendingWatcherKinds
            pendingWatcherKinds = []
            await performExternalSync(includeGitMetadata: remaining.contains(.gitMetadata))
        }
    }

    private func performExternalSync(includeGitMetadata: Bool) async {
        lastAutoSyncAt = Date()
        await refreshStatusAndChanges()
        guard !statusSummary.isMissing else { return }

        let headChanged = statusSummary.lastCommitHash != nil && statusSummary.lastCommitHash != commits.first?.hash
        guard includeGitMetadata || headChanged else { return }

        let newFingerprint = await GitService.refsFingerprint(
            at: repository.path,
            currentBranch: statusSummary.currentBranch
        )
        guard newFingerprint != lastKnownRefsFingerprint else { return }
        lastKnownRefsFingerprint = newFingerprint

        if historyLoadedOnce || selectedTab == .history {
            await loadHistory(reset: true, preserveSelection: true)
        }
        await loadBranchesAndMeta(force: true)
    }

    func stopWatching() {
        sshRefresh?.cancel(); sshRefresh = nil
        watcher?.stop()
        watcher = nil
        pendingWatcherKinds = []
        diffLoadTask?.cancel()
        conflictLoadTask?.cancel()
        commitSelectTask?.cancel()
        commitFileDiffTask?.cancel()
        commitTreeLoadTask?.cancel()
        treeFilePreviewTask?.cancel()
        inlineCompareTask?.cancel()
        inlineCompareDiffTask?.cancel()
        worktreeStatusTask?.cancel()
    }

    // MARK: - Cached Derived Lists

    var changesViewMode: ChangesViewMode {
        appStore?.settings.changesViewMode ?? .changelists
    }

    var modifiedChangesCount: Int {
        changes.filter { change in
            !change.isUntracked
                && change.indexKind != .added
                && change.workTreeKind != .deleted
                && change.indexKind != .deleted
        }.count
    }

    var addedChangesCount: Int {
        changes.filter { $0.isUntracked || $0.indexKind == .added }.count
    }

    var deletedChangesCount: Int {
        changes.filter { $0.workTreeKind == .deleted || $0.indexKind == .deleted }.count
    }

    func setChangesViewMode(_ mode: ChangesViewMode) {
        guard changesViewMode != mode else { return }
        appStore?.setChangesViewMode(mode)
        if let selected = selectedFile {
            let isStagedSelection = mode == .staging ? selectedFileIsStaged : false
            selectedFileIsStaged = isStagedSelection
            diffLoadTask?.cancel()
            diffLoadTask = Task { [weak self] in
                await self?.loadDiff(for: selected, staged: isStagedSelection)
            }
        } else {
            autoSelectFirstFile()
        }
    }

    private var protectedCommitPaths: Set<String> {
        Set(changeListState.lists.filter(\.isExcludedFromCommit).flatMap(\.filePaths))
    }

    var selectedFilesForChangeListCommit: [GitFileChange] {
        let protectedPaths = protectedCommitPaths
        return changes.filter {
            selectedCommitPaths.contains($0.path) && !protectedPaths.contains($0.path)
        }
    }

    /// Returns the single non-protected changelist if all currently checked files belong exclusively to it.
    var selectedCommitChangeList: ChangeList? {
        let selected = selectedFilesForChangeListCommit
        guard !selected.isEmpty else { return nil }
        let selectedSet = Set(selected.map(\.path))
        var matched: ChangeList?
        var coveredCount = 0
        for list in changeListState.lists where !list.isExcludedFromCommit {
            let hits = list.filePaths.reduce(into: 0) { count, path in
                if selectedSet.contains(path) { count += 1 }
            }
            if hits > 0 {
                if matched != nil { return nil }
                matched = list
                coveredCount = hits
            }
        }
        guard let matched, coveredCount == selectedSet.count else { return nil }
        return matched
    }

    func setUseTreeView(_ enabled: Bool) {
        guard useTreeView != enabled else { return }
        appStore?.setUseChangesTreeView(enabled)
    }

    func refreshTreeListsForSettingChange() {
        rebuildTreeLists()
    }

    func toggleTreeDirectoryCollapsed(_ collapseKey: String) {
        if collapsedTreeDirectories.contains(collapseKey) {
            collapsedTreeDirectories.remove(collapseKey)
        } else {
            collapsedTreeDirectories.insert(collapseKey)
        }
    }

    func checkState(forFilePaths paths: [String], isProtected: Bool = false) -> ChangeListCheckState {
        guard !isProtected, !paths.isEmpty else { return .none }
        var checkedCount = 0
        for path in paths {
            if selectedCommitPaths.contains(path) {
                checkedCount += 1
            }
        }
        if checkedCount == 0 { return .none }
        if checkedCount == paths.count { return .all }
        return .partial
    }

    func toggleFilesCommitSelection(_ paths: [String], isProtected: Bool = false) {
        guard !isProtected, !paths.isEmpty else { return }
        let state = checkState(forFilePaths: paths, isProtected: isProtected)
        if state == .all {
            selectedCommitPaths.subtract(paths)
            manuallyUncheckedPaths.formUnion(paths)
        } else {
            selectedCommitPaths.formUnion(paths)
            manuallyUncheckedPaths.subtract(paths)
        }
        syncCommitComposerForCurrentSelection()
    }

    func checkState(for section: ChangeListSection) -> ChangeListCheckState {
        checkState(
            forFilePaths: section.allActiveFiles.map(\.path),
            isProtected: section.list.isExcludedFromCommit
        )
    }

    private func rebuildFilteredFileLists() {
        let query = fileFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stagedRaw = changes.filter { $0.isStaged && !$0.isConflicted }
        let unstagedRaw = changes.filter { $0.isUnstaged || $0.isUntracked || $0.isConflicted }

        hasStagedChanges = !stagedRaw.isEmpty
        if query.isEmpty {
            stagedFiles = stagedRaw
            unstagedFiles = unstagedRaw
        } else {
            stagedFiles = stagedRaw.filter { $0.path.lowercased().contains(query) }
            unstagedFiles = unstagedRaw.filter { $0.path.lowercased().contains(query) }
        }
        if useTreeView {
            rebuildTreeLists(includeSections: false, stagedRaw: stagedRaw, unstagedRaw: unstagedRaw)
        }
        reconcileAndRebuildChangeLists(query: query)
    }

    private func rebuildTreeLists(
        includeSections: Bool = true,
        stagedRaw: [GitFileChange]? = nil,
        unstagedRaw: [GitFileChange]? = nil
    ) {
        guard useTreeView else {
            stagedTreeRows = []
            unstagedTreeRows = []
            allStagedTreeRows = []
            allUnstagedTreeRows = []
            if includeSections {
                rebuildChangeListSectionsOnly()
            }
            return
        }
        let query = fileFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawStaged = stagedRaw ?? changes.filter { $0.isStaged && !$0.isConflicted }
        let rawUnstaged = unstagedRaw ?? changes.filter { $0.isUnstaged || $0.isUntracked || $0.isConflicted }

        stagedTreeRows = FlatFileTreeRow.flatten(
            changes: stagedFiles,
            staged: true,
            collapsedDirectories: collapsedTreeDirectories,
            scopeKey: "staged"
        )
        unstagedTreeRows = FlatFileTreeRow.flatten(
            changes: unstagedFiles,
            staged: false,
            collapsedDirectories: collapsedTreeDirectories,
            scopeKey: "unstaged"
        )
        if query.isEmpty {
            allStagedTreeRows = stagedTreeRows
            allUnstagedTreeRows = unstagedTreeRows
        } else {
            allStagedTreeRows = FlatFileTreeRow.flatten(
                changes: rawStaged,
                staged: true,
                collapsedDirectories: collapsedTreeDirectories,
                scopeKey: "staged"
            )
            allUnstagedTreeRows = FlatFileTreeRow.flatten(
                changes: rawUnstaged,
                staged: false,
                collapsedDirectories: collapsedTreeDirectories,
                scopeKey: "unstaged"
            )
        }
        if includeSections {
            rebuildChangeListSectionsOnly(query: query)
        }
    }

    private func reconcileAndRebuildChangeLists(query: String) {
        let reconciled = ChangeListReconciler.reconcile(state: changeListState, currentChanges: changes)
        if reconciled != changeListState {
            changeListState = reconciled
            persistChangeListState()
        }

        let currentPathSet = Set(changes.map(\.path))
        manuallyUncheckedPaths.formIntersection(currentPathSet)

        let protectedPaths = protectedCommitPaths
        selectedCommitPaths.formIntersection(currentPathSet)
        selectedCommitPaths.subtract(protectedPaths)

        if let activeList = changeListState.lists.first(where: \.isActive), !activeList.isExcludedFromCommit {
            for path in activeList.filePaths where currentPathSet.contains(path) {
                if !knownActiveChangePaths.contains(path) && !manuallyUncheckedPaths.contains(path) {
                    selectedCommitPaths.insert(path)
                }
            }
        }
        knownActiveChangePaths = currentPathSet

        rebuildChangeListSectionsOnly(query: query)
    }

    private func rebuildChangeListSectionsOnly(query precomputedQuery: String? = nil) {
        let query = precomputedQuery ?? fileFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let changeByPath = Dictionary(changes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

        changeListSections = changeListState.lists.map { list in
            var allActive: [GitFileChange] = []
            var cleanRemembered = 0
            for path in list.filePaths {
                if let change = changeByPath[path] {
                    allActive.append(change)
                } else if list.isExcludedFromCommit {
                    cleanRemembered += 1
                }
            }
            let filtered: [GitFileChange]
            if query.isEmpty {
                filtered = allActive
            } else {
                filtered = allActive.filter { $0.path.lowercased().contains(query) }
            }
            let treeRows: [FlatFileTreeRow]
            let allTreeRows: [FlatFileTreeRow]
            if useTreeView {
                let scopeKey = "cl:\(list.id.uuidString)"
                treeRows = FlatFileTreeRow.flatten(
                    changes: filtered,
                    staged: false,
                    collapsedDirectories: collapsedTreeDirectories,
                    scopeKey: scopeKey
                )
                if query.isEmpty {
                    allTreeRows = treeRows
                } else {
                    allTreeRows = FlatFileTreeRow.flatten(
                        changes: allActive,
                        staged: false,
                        collapsedDirectories: collapsedTreeDirectories,
                        scopeKey: scopeKey
                    )
                }
            } else {
                treeRows = []
                allTreeRows = []
            }
            return ChangeListSection(
                list: list,
                files: filtered,
                allActiveFiles: allActive,
                treeRows: treeRows,
                allTreeRows: allTreeRows,
                rememberedCleanCount: cleanRemembered
            )
        }

        allUnversionedFiles = ChangeListReconciler.unversionedChanges(state: changeListState, currentChanges: changes)
        if query.isEmpty {
            unversionedFiles = allUnversionedFiles
        } else {
            unversionedFiles = allUnversionedFiles.filter { $0.path.lowercased().contains(query) }
        }
        if useTreeView {
            unversionedTreeRows = FlatFileTreeRow.flatten(
                changes: unversionedFiles,
                staged: false,
                collapsedDirectories: collapsedTreeDirectories,
                scopeKey: "unversioned"
            )
            if query.isEmpty {
                allUnversionedTreeRows = unversionedTreeRows
            } else {
                allUnversionedTreeRows = FlatFileTreeRow.flatten(
                    changes: allUnversionedFiles,
                    staged: false,
                    collapsedDirectories: collapsedTreeDirectories,
                    scopeKey: "unversioned"
                )
            }
        } else {
            unversionedTreeRows = []
            allUnversionedTreeRows = []
        }
    }

    private func persistChangeListState() {
        appStore?.saveChangeListState(changeListState, for: repository.id)
    }

    func relativeDate(for commit: GitCommit) -> String {
        let lang = L10n.current
        if commitRelativeDatesLanguage == lang, let cached = commitRelativeDates[commit.hash] {
            return cached
        }
        return DateDisplay.relativeString(from: commit.authorDate, language: lang)
    }

    func rebuildLocalizedRelativeDates(for language: AppLanguage) {
        let now = Date()
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.unitsStyle = .short
        var dates: [String: String] = [:]
        dates.reserveCapacity(commits.count)
        for commit in commits {
            dates[commit.hash] = formatter.localizedString(for: commit.authorDate, relativeTo: now)
        }
        commitRelativeDates = dates
        commitRelativeDatesLanguage = language
    }

    var localBranches: [GitBranch] { branches.filter { !$0.isRemote } }
    var remoteBranches: [GitBranch] { branches.filter { $0.isRemote } }

    var canCommit: Bool {
        let hasMessage = !commitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isAmend { return hasMessage && !isBusy }
        if changesViewMode == .changelists {
            return hasMessage && !selectedFilesForChangeListCommit.isEmpty && !isBusy
        }
        return hasMessage && hasStagedChanges && !isBusy
    }

    // MARK: - Loading & Refresh

    /// Loads once for a cached workspace instance; subsequent tab switches trigger a lightweight freshness check.
    func loadInitialIfNeeded() async {
        if hasLoadedInitial {
            startWatchingIfNeeded()
            if appStore?.settings.autoRefreshEnabled == true {
                Task { [weak self] in
                    await self?.syncIfStale()
                }
            }
            return
        }
        await loadInitial()
    }

    /// Default tab is Commit History, so load status/changes, branches, and history concurrently.
    func loadInitial() async {
        hasLoadedInitial = true
        async let statusTask: Void = refreshStatusAndChanges()
        async let branchesTask = GitService.branches(at: repository.path)
        async let worktreesTask = GitService.worktrees(at: repository.path)
        async let historyTask: Void = loadHistoryIfNeeded()
        _ = await (statusTask, historyTask)
        if let fetchedBranches = try? await branchesTask {
            branches = fetchedBranches
        }
        if let fetchedWorktrees = try? await worktreesTask {
            worktrees = fetchedWorktrees
            refreshWorktreeQuickStatuses()
        }
        lastKnownRefsFingerprint = await GitService.refsFingerprint(
            at: repository.path,
            currentBranch: statusSummary.currentBranch
        )
        lastAutoSyncAt = Date()
        startWatchingIfNeeded()
        Task { [weak self] in
            await self?.loadRefDrawerMeta()
        }
    }

    private func loadRefDrawerMeta() async {
        async let t = GitService.tags(at: repository.path)
        async let s = GitService.stashes(at: repository.path)
        tags = (try? await t) ?? []
        stashes = (try? await s) ?? []
    }

    func refreshAll() async {
        await refreshStatusAndChanges()
        switch selectedTab {
        case .changes:
            if let file = selectedFile {
                await loadDiff(for: file, staged: selectedFileIsStaged)
            }
            await loadBranchesAndMeta(force: true)
        case .history:
            await loadHistory(reset: true)
            await loadBranchesAndMeta(force: true)
        case .branches:
            await loadBranchesAndMeta(force: true)
        case .stats:
            await loadStats(force: true)
            await loadBranchesAndMeta(force: true)
        }
        if !statusSummary.isMissing {
            lastKnownRefsFingerprint = await GitService.refsFingerprint(
                at: repository.path,
                currentBranch: statusSummary.currentBranch
            )
        }
        lastAutoSyncAt = Date()
    }

    func refreshStatusAndChanges() async {
        let path = repository.path
        guard GitService.isGitRepository(at: path) else {
            statusSummary = .missing
            appStore?.statusSummaries[repository.id] = .missing
            return
        }

        let snapshot = await GitService.workspaceSnapshot(at: path)
        operationInProgress = await GitService.currentOperation(at: path)
        statusSummary = snapshot.summary
        appStore?.statusSummaries[repository.id] = snapshot.summary
        changes = snapshot.changes

        if let sel = selectedFile {
            let stillExists: GitFileChange?
            if changesViewMode == .changelists {
                stillExists = snapshot.changes.first { $0.path == sel.path }
            } else {
                stillExists = snapshot.changes.first {
                    $0.path == sel.path && (selectedFileIsStaged ? $0.isStaged : ($0.isUnstaged || $0.isUntracked || $0.isConflicted))
                }
            }
            if let updated = stillExists {
                selectedFile = updated
                if updated.isConflicted {
                    diffLoadTask?.cancel()
                    activeDiffFiles = []
                    if activeConflictFile?.path != updated.path
                        || activeConflictFile == nil
                        || activeConflictFile?.hasAnySelection == false {
                        loadConflictFile(for: updated, force: true)
                    }
                } else {
                    conflictLoadTask?.cancel()
                    activeConflictFile = nil
                    diffLoadTask?.cancel()
                    diffLoadTask = Task { [weak self] in
                        await self?.loadDiff(for: updated, staged: self?.selectedFileIsStaged ?? false)
                    }
                }
            } else {
                activeConflictFile = nil
                autoSelectFirstFile()
            }
        } else {
            activeConflictFile = nil
            autoSelectFirstFile()
        }
    }

    private func autoSelectFirstFile() {
        if changesViewMode == .changelists {
            if let first = changeListSections.first(where: { !$0.files.isEmpty })?.files.first
                ?? unversionedFiles.first
                ?? changes.first {
                selectFile(first, staged: false)
            } else {
                selectedFile = nil
                activeDiffFiles = []
            }
            return
        }
        if let firstUnstaged = unstagedFiles.first {
            selectFile(firstUnstaged, staged: false)
        } else if let firstStaged = stagedFiles.first {
            selectFile(firstStaged, staged: true)
        } else {
            selectedFile = nil
            activeDiffFiles = []
        }
    }

    func selectFile(_ file: GitFileChange, staged: Bool) {
        selectedFile = file
        selectedFileIsStaged = staged
        if file.isConflicted {
            diffLoadTask?.cancel()
            activeDiffFiles = []
            loadConflictFile(for: file, force: true)
        } else {
            conflictLoadTask?.cancel()
            activeConflictFile = nil
            diffLoadTask?.cancel()
            diffLoadTask = Task { [weak self] in
                await self?.loadDiff(for: file, staged: staged)
            }
        }
    }

    func selectFirstConflictedFile() {
        if let first = conflictedFiles.first {
            selectFile(first, staged: false)
        }
    }

    func loadConflictFile(for file: GitFileChange, force: Bool = false) {
        if !force && activeConflictFile?.path == file.path && activeConflictFile?.hasAnySelection == true {
            return
        }
        conflictLoadTask?.cancel()
        isLoadingConflict = true
        let repoPath = repository.path
        let filePath = file.path
        conflictLoadTask = Task { [weak self] in
            let parsed = await Task.detached(priority: .userInitiated) {
                ConflictParser.loadFromDisk(repoPath: repoPath, filePath: filePath)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.activeConflictFile = parsed
            self.isLoadingConflict = false
        }
    }

    func setConflictChoice(_ choice: ConflictResolutionChoice, forBlockId blockId: Int) {
        guard var current = activeConflictFile else { return }
        for idx in current.segments.indices {
            if case var .conflict(block) = current.segments[idx], block.id == blockId {
                block.choice = choice
                current.segments[idx] = .conflict(block)
                activeConflictFile = current
                return
            }
        }
    }

    func resolveAllConflictBlocks(with choice: ConflictResolutionChoice) {
        guard var current = activeConflictFile else { return }
        for idx in current.segments.indices {
            if case var .conflict(block) = current.segments[idx] {
                block.choice = choice
                current.segments[idx] = .conflict(block)
            }
        }
        activeConflictFile = current
    }

    func resetAllConflictChoices() {
        resolveAllConflictBlocks(with: .unresolved)
    }

    func saveAndStageResolvedConflict() async {
        guard let conflictFile = activeConflictFile else { return }
        guard conflictFile.allResolved, let rendered = ConflictParser.render(file: conflictFile) else {
            appStore?.showToast(
                L10n.t("请先解决文件中的所有冲突块", "Resolve all conflict blocks in this file first"),
                isError: true
            )
            return
        }
        if ConflictParser.containsConflictMarkers(rendered) {
            appStore?.showToast(
                L10n.t("内容中仍包含冲突标记（<<<<<<< / ======= / >>>>>>>），请先清理", "Content still contains conflict markers; clean them before saving"),
                isError: true
            )
            return
        }

        isBusy = true
        busyMessage = L10n.t("正在保存并标记已解决...", "Saving and staging resolved file...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
        }

        do {
            try await GitService.saveResolvedFileAndStage(
                at: repository.path,
                filePath: conflictFile.path,
                content: rendered
            )
            activeConflictFile = nil
            await refreshStatusAndChanges()
            lastAutoSyncAt = Date()
            if hasConflicts {
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("已解决 \(conflictFile.path)，还有 \(conflictedFiles.count) 个冲突待处理", "Resolved \(conflictFile.path); \(conflictedFiles.count) remaining"))
            } else {
                prefillOperationCommitMessageIfEmpty()
                appStore?.showToast(L10n.t("全部冲突已解决，可以点击完成合并/继续操作", "All conflicts resolved; ready to continue"))
            }
        } catch {
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func markConflictedFileResolved(_ file: GitFileChange) async {
        let repoPath = repository.path
        let onDisk = await Task.detached { ConflictParser.loadFromDisk(repoPath:repoPath,filePath:file.path) }.value
        if !onDisk.existsOnDisk,let route = SSHGitRoute.route(repoPath) {
            let url = URL(fileURLWithPath:repoPath).appendingPathComponent(file.path)
            guard (try? await route.exists(url)) == false else {
                appStore?.showToast(L10n.t("无法读取远程冲突文件","Could not read remote conflict file"),isError:true)
                return
            }
        }
        if onDisk.existsOnDisk && !onDisk.isBinary && onDisk.totalConflictCount > 0 {
            appStore?.showToast(
                L10n.t("文件中仍有 \(onDisk.totalConflictCount) 处冲突标记，请先解决后再标记", "\(onDisk.totalConflictCount) conflict marker(s) remain in this file"),
                isError: true
            )
            activeConflictFile = onDisk
            return
        }

        isBusy = true
        busyMessage = L10n.t("正在标记为已解决...", "Marking as resolved...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
        }

        do {
            if onDisk.existsOnDisk {
                try await GitService.stageFile(at: repository.path, filePath: file.path)
            } else {
                try await GitService.resolveConflictByDeleting(at: repository.path, filePath: file.path)
            }
            activeConflictFile = nil
            await refreshStatusAndChanges()
            lastAutoSyncAt = Date()
            if hasConflicts {
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("已标记解决，还有 \(conflictedFiles.count) 个冲突待处理", "Marked resolved; \(conflictedFiles.count) remaining"))
            } else {
                prefillOperationCommitMessageIfEmpty()
                appStore?.showToast(L10n.t("全部冲突已解决，可以继续完成操作", "All conflicts resolved; ready to continue"))
            }
        } catch {
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func resolveWholeFileConflict(_ file: GitFileChange, strategy: WholeFileConflictStrategy) async {
        isBusy = true
        busyMessage = L10n.t("正在应用冲突决策...", "Applying conflict resolution...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
        }

        do {
            switch strategy {
            case .ours:
                try await GitService.resolveConflictUsingOurs(at: repository.path, filePath: file.path)
            case .theirs:
                try await GitService.resolveConflictUsingTheirs(at: repository.path, filePath: file.path)
            case .delete:
                try await GitService.resolveConflictByDeleting(at: repository.path, filePath: file.path)
            }
            activeConflictFile = nil
            await refreshStatusAndChanges()
            lastAutoSyncAt = Date()
            if hasConflicts {
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("已处理 \(file.fileName)，还有 \(conflictedFiles.count) 个冲突待处理", "Resolved \(file.fileName); \(conflictedFiles.count) remaining"))
            } else {
                prefillOperationCommitMessageIfEmpty()
                appStore?.showToast(L10n.t("全部冲突已解决，可以继续完成操作", "All conflicts resolved; ready to continue"))
            }
        } catch {
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func abortCurrentOperation() async {
        guard let op = operationInProgress else { return }
        await performAction(op.kind.abortTitle(in: L10n.current)) {
            try await GitService.abortOperation(at: self.repository.path, kind: op.kind)
            self.activeConflictFile = nil
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce {
                await self.loadHistory(reset: true, preserveSelection: true)
            }
        }
    }

    func skipCurrentOperation() async {
        guard let op = operationInProgress, op.kind == .rebase || op.kind == .cherryPick || op.kind == .revert else { return }
        isBusy = true
        busyMessage = op.kind.skipTitle(in: L10n.current)
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }

        do {
            try await GitService.skipOperation(at: repository.path, kind: op.kind)
            activeConflictFile = nil
            await refreshStatusAndChanges()
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            if hasConflicts {
                selectedTab = .changes
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("已跳过当前提交，下一个提交存在冲突", "Skipped commit; next commit has conflicts"), isError: true)
            } else {
                appStore?.showToast(L10n.t("已跳过当前提交", "Skipped commit"))
            }
        } catch {
            await refreshStatusAndChanges()
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func recoverFromReflog(branchName: String, commitHash: String, checkout: Bool) async -> String? {
        do {
            try await GitService.recoverCommitAsBranch(
                at: repository.path,
                branchName: branchName,
                commitHash: commitHash,
                checkout: checkout
            )
            await refreshStatusAndChanges()
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            appStore?.showToast(L10n.t("已创建恢复分支 \(branchName)", "Created recovery branch \(branchName)"))
            return nil
        } catch {
            return BranchActionError.detail(error)
        }
    }

    func openInteractiveRebase(baseRef: String, displayName: String, isRoot: Bool = false) {
        activeInteractiveRebaseRequest = InteractiveRebaseRequest(
            baseRef: baseRef,
            baseDisplayName: displayName,
            isRootRebase: isRoot
        )
    }

    func rebaseOnto(branchName: String, autoStash: Bool = false) async {
        isBusy = true
        busyMessage = L10n.t("变基到 \(branchName)...", "Rebasing onto \(branchName)...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }

        do {
            let outcome = try await GitService.rebase(at: repository.path, onto: branchName, autoStash: autoStash)
            await refreshStatusAndChanges()
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            switch outcome {
            case .completed:
                appStore?.showToast(L10n.t("已变基到 \(branchName)", "Rebased onto \(branchName)"))
            case .pausedForConflict:
                selectedTab = .changes
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("变基产生冲突，请解决冲突后继续变基", "Rebase hit conflicts. Resolve them and continue."), isError: true)
            case .pausedForEdit:
                appStore?.showToast(L10n.t("变基已暂停，请完成编辑后继续变基", "Rebase paused. Finish editing and continue."))
            }
        } catch {
            await refreshStatusAndChanges()
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    /// Returns an error message on failure, or `nil` when the rebase completed or paused cleanly.
    func executeInteractiveRebase(plan: InteractiveRebasePlan) async -> String? {
        isBusy = true
        busyMessage = L10n.t("执行交互式变基...", "Running interactive rebase...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }

        do {
            let outcome = try await GitService.runInteractiveRebase(at: repository.path, plan: plan)
            await refreshStatusAndChanges()
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            switch outcome {
            case .completed:
                appStore?.showToast(L10n.t("交互式变基已完成", "Interactive rebase completed"))
            case .pausedForConflict:
                selectedTab = .changes
                selectFirstConflictedFile()
                appStore?.showToast(L10n.t("交互式变基产生冲突，请解决后继续变基", "Interactive rebase paused with conflicts."), isError: true)
            case .pausedForEdit:
                appStore?.showToast(L10n.t("已停在 Edit 提交处，修改后点击顶部「继续变基」", "Paused for Edit. Modify files and click Continue Rebase."))
            }
            return nil
        } catch {
            await refreshStatusAndChanges()
            let message = error.localizedDescription
            errorMessage = message
            appStore?.showToast(message, isError: true)
            return message
        }
    }

    func continueCurrentOperation() async {
        guard let op = operationInProgress else { return }
        guard !hasConflicts else {
            appStore?.showToast(
                L10n.t("仍有 \(conflictedFiles.count) 个冲突文件未解决", "\(conflictedFiles.count) conflicted file(s) remain"),
                isError: true
            )
            return
        }

        isBusy = true
        busyMessage = op.kind.continueTitle(in: L10n.current)
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }

        do {
            try await GitService.continueOperation(at: repository.path, kind: op.kind)
            activeConflictFile = nil
            await refreshStatusAndChanges()
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            appStore?.showToast(L10n.t("\(op.kind.continueTitle(in: L10n.current))完成", "\(op.kind.continueTitle(in: L10n.current)) completed"))
        } catch {
            await refreshStatusAndChanges()
            if hasConflicts {
                selectedTab = .changes
                selectFirstConflictedFile()
                errorMessage = nil
                appStore?.showToast(
                    L10n.t("下一步仍存在 \(conflictedFiles.count) 个冲突文件，请继续解决", "\(conflictedFiles.count) conflict(s) detected in the next step")
                )
            } else {
                errorMessage = error.localizedDescription
                appStore?.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func prefillOperationCommitMessageIfEmpty() {
        guard commitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let defaultMsg = operationInProgress?.defaultCommitMessage else {
            return
        }
        let cleanLines = defaultMsg
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        let cleaned = cleanLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let parts = cleaned.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        commitSummary = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if parts.count > 1 {
            commitBody = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func loadDiff(for file: GitFileChange, staged: Bool) async {
        isLoadingDiff = true
        defer { isLoadingDiff = false }
        do {
            let files: [DiffFile]
            if changesViewMode == .changelists {
                files = try await GitService.diffAgainstHead(at: repository.path, file: file)
            } else {
                files = try await GitService.diff(at: repository.path, file: file, staged: staged)
            }
            guard !Task.isCancelled else { return }
            activeDiffFiles = files
        } catch {
            guard !Task.isCancelled else { return }
            activeDiffFiles = []
        }
    }

    // MARK: - Staging & Hunk Actions

    func performAction(_ label: String, onFailure: ((Error) -> Void)? = nil, operation: @escaping () async throws -> Void) async {
        isBusy = true
        busyMessage = label
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }
        do {
            try await operation()
            await refreshStatusAndChanges()
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            appStore?.showToast(L10n.t("\(label)完成", "\(label) completed"))
        } catch {
            await refreshStatusAndChanges()
            if let onFailure {
                onFailure(error)
                return
            }
            if hasConflicts {
                selectedTab = .changes
                selectFirstConflictedFile()
                errorMessage = nil
                appStore?.showToast(
                    L10n.t(
                        "检测到 \(conflictedFiles.count) 个冲突文件，请在右侧解决冲突",
                        "Detected \(conflictedFiles.count) conflicted file(s); resolve them on the right"
                    )
                )
            } else {
                errorMessage = error.localizedDescription
                appStore?.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func stageFile(_ file: GitFileChange) async {
        do {
            try await GitService.stageFile(at: repository.path, filePath: file.path)
            await refreshStatusAndChanges()
        } catch {
            appStore?.showToast(L10n.t("暂存失败：\(error.localizedDescription)", "Stage failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func unstageFile(_ file: GitFileChange) async {
        do {
            try await GitService.unstageFile(at: repository.path, filePath: file.path)
            await refreshStatusAndChanges()
        } catch {
            appStore?.showToast(L10n.t("取消暂存失败：\(error.localizedDescription)", "Unstage failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func stageAll() async {
        do {
            try await GitService.stageAll(at: repository.path)
            await refreshStatusAndChanges()
        } catch {
            appStore?.showToast(L10n.t("全部暂存失败：\(error.localizedDescription)", "Stage all failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func unstageAll() async {
        do {
            try await GitService.unstageAll(at: repository.path)
            await refreshStatusAndChanges()
        } catch {
            appStore?.showToast(L10n.t("取消全部暂存失败：\(error.localizedDescription)", "Unstage all failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func discardFile(_ file: GitFileChange) async {
        do {
            try await GitService.discardFile(at: repository.path, file: file)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已丢弃 \(file.fileName) 的改动", "Discarded changes in \(file.fileName)"))
        } catch {
            appStore?.showToast(L10n.t("丢弃失败：\(error.localizedDescription)", "Discard failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func stageHunk(file: DiffFile, hunk: DiffHunk) async {
        do {
            try await GitService.stageHunk(at: repository.path, filePath: file.newPath, oldPath: file.oldPath, hunk: hunk)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已暂存该代码块", "Staged hunk"))
        } catch {
            appStore?.showToast(L10n.t("暂存代码块失败：\(error.localizedDescription)", "Stage hunk failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func unstageHunk(file: DiffFile, hunk: DiffHunk) async {
        do {
            try await GitService.unstageHunk(at: repository.path, filePath: file.newPath, oldPath: file.oldPath, hunk: hunk)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已取消暂存该代码块", "Unstaged hunk"))
        } catch {
            appStore?.showToast(L10n.t("取消暂存失败：\(error.localizedDescription)", "Unstage hunk failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func discardHunk(file: DiffFile, hunk: DiffHunk) async {
        do {
            try await GitService.discardHunk(at: repository.path, filePath: file.newPath, oldPath: file.oldPath, hunk: hunk)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已回滚该代码块", "Discarded hunk"))
        } catch {
            appStore?.showToast(L10n.t("回滚代码块失败：\(error.localizedDescription)", "Discard hunk failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func stageLines(file: DiffFile, lineIDs: Set<Int>) async {
        guard !lineIDs.isEmpty else { return }
        do {
            try await GitService.stageLines(at: repository.path, file: file, selectedLineIDs: lineIDs)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已暂存选中的 \(lineIDs.count) 行变更", "Staged \(lineIDs.count) selected line(s)"))
        } catch {
            appStore?.showToast(L10n.t("暂存选中行失败：\(error.localizedDescription)", "Stage lines failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func unstageLines(file: DiffFile, lineIDs: Set<Int>) async {
        guard !lineIDs.isEmpty else { return }
        do {
            try await GitService.unstageLines(at: repository.path, file: file, selectedLineIDs: lineIDs)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已取消暂存选中的 \(lineIDs.count) 行变更", "Unstaged \(lineIDs.count) selected line(s)"))
        } catch {
            appStore?.showToast(L10n.t("取消暂存选中行失败：\(error.localizedDescription)", "Unstage lines failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func discardLines(file: DiffFile, lineIDs: Set<Int>) async {
        guard !lineIDs.isEmpty else { return }
        do {
            try await GitService.discardLines(at: repository.path, file: file, selectedLineIDs: lineIDs)
            await refreshStatusAndChanges()
            appStore?.showToast(L10n.t("已回滚选中的 \(lineIDs.count) 行变更", "Discarded \(lineIDs.count) selected line(s)"))
        } catch {
            appStore?.showToast(L10n.t("回滚选中行失败：\(error.localizedDescription)", "Discard lines failed: \(error.localizedDescription)"), isError: true)
        }
    }

    // MARK: - Commit & AI

    func toggleAmend(_ enabled: Bool) async {
        isAmend = enabled
        if enabled && commitSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let last = await GitService.lastCommitMessage(at: repository.path)
            commitSummary = last.subject
            commitBody = last.body
        }
    }

    func submitCommit() async {
        guard canCommit else { return }
        let summary = commitSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = commitBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullMessage = body.isEmpty ? summary : "\(summary)\n\n\(body)"

        let shouldPush = pushAfterCommit
        let amend = isAmend
        isBusy = true
        busyMessage = amend ? L10n.t("正在修补提交...", "Amending commit...") : L10n.t("正在提交...", "Committing...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }

        let usingChangeLists = changesViewMode == .changelists
        let checkedBeforeCommit = selectedCommitPaths
        var didCommit = false
        do {
            let committedListId = usingChangeLists ? selectedCommitChangeList?.id : nil
            let committedFiles = usingChangeLists ? selectedFilesForChangeListCommit : []
            if usingChangeLists {
                try await GitService.commitSelectedFiles(
                    at: repository.path,
                    files: committedFiles,
                    message: fullMessage,
                    amend: amend,
                    expected: statusSummary,
                    protectedPaths: protectedCommitPaths
                )
                let committedPaths = Set(committedFiles.map(\.path))
                selectedCommitPaths.subtract(committedPaths)
                manuallyUncheckedPaths.subtract(committedPaths)
                if let committedListId {
                    draftMessagesByChangeList.removeValue(forKey: committedListId)
                }
                activeDraftChangeListId = nil
            } else {
                try await GitService.commit(at: repository.path, message: fullMessage, amend: amend)
            }
            didCommit = true
            commitSummary = ""
            commitBody = ""
            isAmend = false
            if shouldPush {
                busyMessage = L10n.t("正在推送...", "Pushing...")
                if let choice = try await GitService.pushChoice(at: repository.path) {
                    pendingPush = choice
                    appStore?.showToast(L10n.t("已提交，请选择推送目标", "Committed. Choose a push destination."))
                } else {
                    try await GitService.push(at: repository.path)
                    appStore?.showToast(L10n.t("已提交并推送到远端", "Committed and pushed to remote"))
                }
            } else {
                appStore?.showToast(L10n.t("提交成功", "Commit succeeded"))
            }
            await refreshStatusAndChanges()
            if historyLoadedOnce {
                await loadHistory(reset: true)
            }
            await loadBranchesAndMeta(force: true)
            if !statusSummary.isMissing {
                lastKnownRefsFingerprint = await GitService.refsFingerprint(
                    at: repository.path,
                    currentBranch: statusSummary.currentBranch
                )
            }
            lastAutoSyncAt = Date()
            Task { await appStore?.loadGlobalStats(force: true) }
        } catch {
            await refreshStatusAndChanges()
            if usingChangeLists && !didCommit {
                // Reconciliation auto-checks new active files. A retry must not widen the selection.
                manuallyUncheckedPaths.formUnion(selectedCommitPaths.subtracting(checkedBeforeCommit))
                selectedCommitPaths.formIntersection(checkedBeforeCommit)
            }
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func clearCommitMessage() {
        commitSummary = ""
        commitBody = ""
        if changesViewMode == .changelists, let activeDraftChangeListId {
            draftMessagesByChangeList[activeDraftChangeListId] = ("", "")
        }
    }

    func generateCommitMessageWithAI() async {
        guard let settings = appStore?.settings else { return }
        if changesViewMode == .changelists && selectedFilesForChangeListCommit.isEmpty {
            appStore?.showToast(
                L10n.t("请先勾选至少一个待提交的文件", "Select at least one file to commit first"),
                isError: true
            )
            return
        }
        isGeneratingAI = true
        defer { isGeneratingAI = false }
        do {
            let diff: String
            if changesViewMode == .changelists {
                diff = try await GitService.diffRawForFiles(
                    at: repository.path,
                    files: selectedFilesForChangeListCommit
                )
            } else {
                diff = try await GitService.stagedDiffRaw(at: repository.path)
            }
            let generated = try await AICommitService.generateCommitMessage(
                diff: diff,
                config: settings.aiConfig,
                language: settings.effectiveCommitLanguage,
                explicitLanguage: settings.aiCommitLanguage != nil
            )
            let lines = generated.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            commitSummary = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? generated
            if lines.count > 1 {
                commitBody = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            appStore?.showToast(L10n.t("AI 已生成提交信息", "AI generated commit message"))
        } catch {
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Changelist Actions

    func createChangeList(
        name: String,
        comment: String,
        accentIndex: Int,
        setActive: Bool,
        excludeFromCommit: Bool,
        initialPaths: [String] = []
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        let newList = ChangeList(
            name: trimmedName,
            comment: comment.trimmingCharacters(in: .whitespacesAndNewlines),
            accentIndex: accentIndex,
            isDefault: false,
            isActive: false,
            isExcludedFromCommit: excludeFromCommit,
            filePaths: []
        )

        var updated = changeListState
        updated.lists.append(newList)
        if !initialPaths.isEmpty {
            updated = ChangeListReconciler.moveFiles(initialPaths, to: newList.id, in: updated)
        }
        if setActive {
            updated = ChangeListReconciler.setActive(listId: newList.id, in: updated)
        }
        changeListState = ChangeListReconciler.normalize(updated)
        if excludeFromCommit {
            selectedCommitPaths.subtract(initialPaths)
        } else if !initialPaths.isEmpty {
            let initialSet = Set(initialPaths)
            let allCurrentPaths = Set(changes.map(\.path))
            let otherPaths = allCurrentPaths.subtracting(initialSet)
            selectedCommitPaths = initialSet.intersection(allCurrentPaths)
            manuallyUncheckedPaths.formUnion(otherPaths)
            manuallyUncheckedPaths.subtract(initialSet)
        } else if setActive {
            selectedCommitPaths.formUnion(initialPaths)
            manuallyUncheckedPaths.subtract(initialPaths)
        }
        persistChangeListState()
        rebuildChangeListSectionsOnly()
        if !excludeFromCommit && !initialPaths.isEmpty {
            syncCommitComposerForCurrentSelection()
        }
        appStore?.showToast(L10n.t("已创建变更列表「\(trimmedName)」", "Created changelist \"\(trimmedName)\""))
    }

    func updateChangeList(
        id: UUID,
        name: String,
        comment: String,
        accentIndex: Int,
        setActive: Bool,
        excludeFromCommit: Bool
    ) {
        guard let idx = changeListState.lists.firstIndex(where: { $0.id == id }) else { return }
        var updated = changeListState
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.lists[idx].isDefault {
            updated.lists[idx].name = trimmedName
        } else if !trimmedName.isEmpty {
            updated.lists[idx].name = trimmedName
        }
        updated.lists[idx].comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.lists[idx].accentIndex = accentIndex
        updated.lists[idx].isExcludedFromCommit = excludeFromCommit

        let memberPaths = updated.lists[idx].filePaths
        if setActive {
            updated = ChangeListReconciler.setActive(listId: id, in: updated)
        }
        let reconciled = ChangeListReconciler.reconcile(state: updated, currentChanges: changes)
        changeListState = reconciled
        if excludeFromCommit {
            selectedCommitPaths.subtract(memberPaths)
        }
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func deleteChangeList(id: UUID) {
        guard let target = changeListState.lists.first(where: { $0.id == id }), !target.isDefault else { return }
        let displayName = target.displayName(in: L10n.current)
        let updated = ChangeListReconciler.deleteList(listId: id, in: changeListState)
        draftMessagesByChangeList.removeValue(forKey: id)
        if activeDraftChangeListId == id {
            activeDraftChangeListId = nil
        }
        changeListState = ChangeListReconciler.reconcile(state: updated, currentChanges: changes)
        persistChangeListState()
        rebuildChangeListSectionsOnly()
        syncCommitComposerForCurrentSelection()
        appStore?.showToast(L10n.t("已删除变更列表「\(displayName)」", "Deleted changelist \"\(displayName)\""))
    }

    func setActiveChangeList(id: UUID) {
        changeListState = ChangeListReconciler.setActive(listId: id, in: changeListState)
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func toggleChangeListCollapsed(id: UUID) {
        guard let idx = changeListState.lists.firstIndex(where: { $0.id == id }) else { return }
        changeListState.lists[idx].isCollapsed.toggle()
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func setAllChangeListsCollapsed(_ collapsed: Bool) {
        for idx in changeListState.lists.indices {
            changeListState.lists[idx].isCollapsed = collapsed
        }
        isUnversionedCollapsed = collapsed
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func toggleChangeListProtection(id: UUID) {
        guard let idx = changeListState.lists.firstIndex(where: { $0.id == id }) else { return }
        let newValue = !changeListState.lists[idx].isExcludedFromCommit
        changeListState.lists[idx].isExcludedFromCommit = newValue
        let memberPaths = changeListState.lists[idx].filePaths
        if newValue {
            selectedCommitPaths.subtract(memberPaths)
        }
        changeListState = ChangeListReconciler.reconcile(state: changeListState, currentChanges: changes)
        persistChangeListState()
        rebuildChangeListSectionsOnly()
        let name = changeListState.lists.first(where: { $0.id == id })?.displayName(in: L10n.current) ?? ""
        appStore?.showToast(
            newValue
                ? L10n.t("已开启「\(name)」不提交保护", "Protected \"\(name)\" from commits")
                : L10n.t("已关闭「\(name)」不提交保护", "Removed commit protection from \"\(name)\"")
        )
    }

    func pruneRememberedPaths(for id: UUID) {
        let currentPathSet = Set(changes.map(\.path))
        changeListState = ChangeListReconciler.pruneCleanRememberedPaths(
            listId: id,
            currentPathSet: currentPathSet,
            in: changeListState
        )
        persistChangeListState()
        rebuildChangeListSectionsOnly()
        appStore?.showToast(L10n.t("已清理已还原的历史保护路径", "Cleared clean remembered paths"))
    }

    func moveFiles(_ paths: [String], to listId: UUID) {
        guard !paths.isEmpty,
              let targetList = changeListState.lists.first(where: { $0.id == listId }) else { return }
        let updated = ChangeListReconciler.moveFiles(paths, to: listId, in: changeListState)
        guard updated != changeListState else { return }
        changeListState = updated
        if targetList.isExcludedFromCommit {
            selectedCommitPaths.subtract(paths)
        } else if targetList.isActive {
            selectedCommitPaths.formUnion(paths)
            manuallyUncheckedPaths.subtract(paths)
        }
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func toggleFileCommitSelection(_ path: String, in list: ChangeList) {
        guard !list.isExcludedFromCommit else { return }
        if selectedCommitPaths.contains(path) {
            selectedCommitPaths.remove(path)
            manuallyUncheckedPaths.insert(path)
        } else {
            selectedCommitPaths.insert(path)
            manuallyUncheckedPaths.remove(path)
        }
        syncCommitComposerForCurrentSelection()
    }

    func toggleChangeListCommitSelection(_ section: ChangeListSection) {
        guard !section.list.isExcludedFromCommit else { return }
        let paths = section.allActiveFiles.map(\.path)
        guard !paths.isEmpty else { return }
        let state = checkState(for: section)
        if state == .all {
            selectedCommitPaths.subtract(paths)
            manuallyUncheckedPaths.formUnion(paths)
        } else {
            selectedCommitPaths.formUnion(paths)
            manuallyUncheckedPaths.subtract(paths)
        }
        syncCommitComposerForCurrentSelection()
    }

    func selectOnlyChangeListForCommit(_ section: ChangeListSection, focusComposer: Bool = false) {
        guard !section.list.isExcludedFromCommit else { return }
        let targetPaths = Set(section.allActiveFiles.map(\.path))
        guard !targetPaths.isEmpty else { return }

        let allCurrentPaths = Set(changes.map(\.path))
        let otherPaths = allCurrentPaths.subtracting(targetPaths)
        selectedCommitPaths = targetPaths
        manuallyUncheckedPaths.formUnion(otherPaths)
        manuallyUncheckedPaths.subtract(targetPaths)

        syncCommitComposerForCurrentSelection()
        if focusComposer {
            commitComposerFocusToken &+= 1
        }
    }

    func selectOnlyFilesForCommit(_ paths: [String], focusComposer: Bool = false) {
        let protectedPaths = protectedCommitPaths
        let currentPaths = Set(changes.map(\.path))
        let targetPaths = Set(paths).intersection(currentPaths).subtracting(protectedPaths)
        guard !targetPaths.isEmpty else { return }

        let otherPaths = currentPaths.subtracting(targetPaths)
        selectedCommitPaths = targetPaths
        manuallyUncheckedPaths.formUnion(otherPaths)
        manuallyUncheckedPaths.subtract(targetPaths)

        syncCommitComposerForCurrentSelection()
        if focusComposer {
            commitComposerFocusToken &+= 1
        }
    }

    private func syncCommitComposerForCurrentSelection() {
        guard let target = selectedCommitChangeList else {
            if let activeId = activeDraftChangeListId {
                saveCommitDraft(for: activeId)
            }
            return
        }

        if let activeId = activeDraftChangeListId {
            if activeId == target.id {
                return
            }
            saveCommitDraft(for: activeId)
        }

        activeDraftChangeListId = target.id

        if let saved = draftMessagesByChangeList[target.id] {
            commitSummary = saved.summary
            commitBody = saved.body
            return
        }

        let trimmedComment = target.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedComment.isEmpty {
            let parts = trimmedComment.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            commitSummary = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmedComment
            commitBody = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return
        }

        if !target.isDefault {
            commitSummary = target.name.trimmingCharacters(in: .whitespacesAndNewlines)
            commitBody = ""
        } else {
            commitSummary = ""
            commitBody = ""
        }
    }

    private func saveCommitDraft(for listId: UUID) {
        let summary = commitSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = commitBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.isEmpty && body.isEmpty {
            if draftMessagesByChangeList[listId]?.summary != "" || draftMessagesByChangeList[listId]?.body != "" {
                draftMessagesByChangeList.removeValue(forKey: listId)
            }
        } else {
            draftMessagesByChangeList[listId] = (commitSummary, commitBody)
        }
    }

    // MARK: - Patch & Source File Actions

    func copyPatchToClipboard(for files: [GitFileChange]) async {
        guard !files.isEmpty else { return }
        do {
            let patch = try await GitService.generatePatch(at: repository.path, files: files)
            guard !patch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                appStore?.showToast(L10n.t("所选文件没有可生成的补丁内容", "No patch content available for selected files"), isError: true)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(patch, forType: .string)
            appStore?.showToast(
                L10n.t("已复制 \(files.count) 个文件的补丁到剪贴板", "Copied patch for \(files.count) file(s) to clipboard")
            )
        } catch {
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func exportPatch(for files: [GitFileChange], defaultName: String) async {
        guard !files.isEmpty else { return }
        do {
            let patch = try await GitService.generatePatch(at: repository.path, files: files)
            guard !patch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                appStore?.showToast(L10n.t("所选文件没有可导出的补丁内容", "No patch content available to export"), isError: true)
                return
            }
            let sanitized = defaultName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let baseName = sanitized.isEmpty ? "changes" : sanitized

            let panel = NSSavePanel()
            panel.title = L10n.t("从本地更改创建补丁", "Create Patch from Local Changes")
            panel.nameFieldStringValue = baseName.hasSuffix(".patch") ? baseName : "\(baseName).patch"
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            if let patchType = UTType(filenameExtension: "patch") {
                panel.allowedContentTypes = [patchType, .plainText]
            } else {
                panel.allowedContentTypes = [.plainText]
            }
            guard panel.runModal() == .OK, let destinationURL = panel.url else { return }
            try patch.write(to: destinationURL, atomically: true, encoding: .utf8)
            appStore?.showToast(
                L10n.t("已保存补丁：\(destinationURL.lastPathComponent)", "Saved patch: \(destinationURL.lastPathComponent)")
            )
        } catch {
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func openSourceFile(_ file: GitFileChange) {
        let fullURL = URL(fileURLWithPath: repository.path).appendingPathComponent(file.path)
        if SSHGitRoute.matches(repository.path) {
            appStore?.activeSession.host?.onOpen?(URL(fileURLWithPath:SSHGitRoute.path(fullURL.path)))
            return
        }
        guard FileManager.default.fileExists(atPath: fullURL.path) else {
            appStore?.showToast(L10n.t("文件已不存在或已被删除", "File does not exist or has been deleted"), isError: true)
            return
        }
        if let open = appStore?.activeSession.host?.onOpen { open(fullURL) }
        else { NSWorkspace.shared.open(fullURL) }
    }

    func revealSourceFileInFinder(_ file: GitFileChange) {
        let fullURL = URL(fileURLWithPath: repository.path).appendingPathComponent(file.path)
        if SSHGitRoute.matches(repository.path) {
            appStore?.activeSession.host?.onOpen?(URL(fileURLWithPath:SSHGitRoute.path(fullURL.path)))
            return
        }
        guard FileManager.default.fileExists(atPath: fullURL.path) else {
            appStore?.showToast(L10n.t("文件已不存在或已被删除", "File does not exist or has been deleted"), isError: true)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([fullURL])
    }

    func stashChangeList(_ section: ChangeListSection) async {
        let paths = section.allActiveFiles.map(\.path)
        guard !paths.isEmpty else { return }
        let name = section.list.displayName(in: L10n.current)
        await performAction(L10n.t("贮藏「\(name)」", "Stash \"\(name)\"")) {
            try await GitService.stashFiles(
                at: self.repository.path,
                filePaths: paths,
                message: name,
                includeUntracked: true
            )
            self.selectedCommitPaths.subtract(paths)
            self.manuallyUncheckedPaths.subtract(paths)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func discardChangeList(_ section: ChangeListSection) async {
        let filesToDiscard = section.allActiveFiles
        guard !filesToDiscard.isEmpty else { return }
        let name = section.list.displayName(in: L10n.current)
        await performAction(L10n.t("丢弃「\(name)」改动", "Discard \"\(name)\"")) {
            for file in filesToDiscard {
                try await GitService.discardFile(at: self.repository.path, file: file)
            }
            let discardedPaths = Set(filesToDiscard.map(\.path))
            self.selectedCommitPaths.subtract(discardedPaths)
            self.manuallyUncheckedPaths.subtract(discardedPaths)
        }
    }

    // MARK: - Unversioned Files Group Actions

    func unversionedCheckState() -> ChangeListCheckState {
        guard !allUnversionedFiles.isEmpty else { return .none }
        var checked = 0
        for file in allUnversionedFiles {
            if selectedCommitPaths.contains(file.path) {
                checked += 1
            }
        }
        if checked == 0 { return .none }
        if checked == allUnversionedFiles.count { return .all }
        return .partial
    }

    func toggleUnversionedSelection() {
        let paths = allUnversionedFiles.map(\.path)
        guard !paths.isEmpty else { return }
        if unversionedCheckState() == .all {
            selectedCommitPaths.subtract(paths)
            manuallyUncheckedPaths.formUnion(paths)
        } else {
            selectedCommitPaths.formUnion(paths)
            manuallyUncheckedPaths.subtract(paths)
        }
        syncCommitComposerForCurrentSelection()
    }

    func toggleUnversionedFileSelection(_ path: String) {
        if selectedCommitPaths.contains(path) {
            selectedCommitPaths.remove(path)
            manuallyUncheckedPaths.insert(path)
        } else {
            selectedCommitPaths.insert(path)
            manuallyUncheckedPaths.remove(path)
        }
        syncCommitComposerForCurrentSelection()
    }

    func moveFilesToUnversioned(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let updated = ChangeListReconciler.unassignFiles(paths, in: changeListState)
        guard updated != changeListState else { return }
        changeListState = updated
        persistChangeListState()
        rebuildChangeListSectionsOnly()
    }

    func stageUnversionedFiles() async {
        let filesToStage = allUnversionedFiles
        guard !filesToStage.isEmpty else { return }
        await performAction(L10n.t("加入版本控制", "Add to version control")) {
            for file in filesToStage {
                try await GitService.stageFile(at: self.repository.path, filePath: file.path)
            }
        }
    }

    func stashUnversionedFiles() async {
        let paths = allUnversionedFiles.map(\.path)
        guard !paths.isEmpty else { return }
        await performAction(L10n.t("贮藏未版本控制文件", "Stash unversioned files")) {
            try await GitService.stashFiles(
                at: self.repository.path,
                filePaths: paths,
                message: L10n.t("未版本控制的文件", "Unversioned Files"),
                includeUntracked: true
            )
            self.selectedCommitPaths.subtract(paths)
            self.manuallyUncheckedPaths.subtract(paths)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func discardUnversionedFiles() async {
        let filesToDiscard = allUnversionedFiles
        guard !filesToDiscard.isEmpty else { return }
        await performAction(L10n.t("将未版本控制文件移到废纸篓", "Move unversioned files to Trash")) {
            for file in filesToDiscard {
                try await GitService.discardFile(at: self.repository.path, file: file)
            }
            let paths = Set(filesToDiscard.map(\.path))
            self.selectedCommitPaths.subtract(paths)
            self.manuallyUncheckedPaths.subtract(paths)
        }
    }

    // MARK: - Sync Actions

    func pull(rebase: Bool = false) async {
        await performAction(rebase ? "Pull (Rebase)" : L10n.t("拉取", "Pull")) {
            try await GitService.pull(at: self.repository.path, rebase: rebase)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func push(tags: Bool = false, forceWithLease: Bool = false) async {
        guard !isBusy, pendingPush == nil else { return }
        do {
            if let choice = try await GitService.pushChoice(at: repository.path, tags: tags, forceWithLease: forceWithLease) {
                pendingPush = choice
                return
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        guard !isBusy, pendingPush == nil else { return }
        await performAction(forceWithLease ? L10n.t("强推 (with-lease)", "Force push (with-lease)") : L10n.t("推送", "Push")) {
            try await GitService.push(at: self.repository.path, tags: tags, forceWithLease: forceWithLease)
            if self.historyLoadedOnce { await self.loadHistory(reset: true, preserveSelection: true) }
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func push(choice: BranchPush, target: BranchPush.Target) async -> String? {
        await performBranchAction(L10n.t("推送", "Push")) {
            try await GitService.push(at: self.repository.path, choice: choice, target: target)
        }
    }

    func fetch(prune: Bool = true) async {
        await performAction(L10n.t("抓取远端", "Fetch")) {
            try await GitService.fetch(at: self.repository.path, prune: prune)
            if self.historyLoadedOnce { await self.loadHistory(reset: true, preserveSelection: true) }
            await self.loadBranchesAndMeta(force: true)
        }
    }

    // MARK: - History

    func loadHistoryIfNeeded() async {
        if !historyLoadedOnce {
            await loadHistory(reset: true)
        }
    }

    func loadHistory(reset: Bool = false, preserveSelection: Bool = false) async {
        if isLoadingHistory { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }

        let initialJump = historyJump
        let previousCommitHash = reset ? selectedCommit?.hash : nil
        let wasSelectingUncommitted = reset && isSelectingUncommittedInHistory

        let skip = reset ? 0 : commits.count
        let pageSize = 200
        do {
            let fetched = try await GitService.commitLog(
                at: repository.path,
                allBranches: historyAllBranches,
                includeRemotes: historyIncludeRemotes,
                topoOrder: historyTopoOrder,
                searchQuery: historySearchQuery,
                limit: pageSize,
                skip: skip
            )
            let updatedCommits: [GitCommit]
            if reset {
                updatedCommits = fetched
            } else {
                let existing = Set(commits.map(\.hash))
                updatedCommits = commits + fetched.filter { !existing.contains($0.hash) }
            }

            // Build graph layout and relative dates off the main thread.
            let lang = L10n.current
            let computed = await Task.detached(priority: .userInitiated) { () -> ([CommitGraphRow], Int, [String: String]) in
                let rows = CommitGraphLayout.build(commits: updatedCommits)
                let maxLanes = min(8, max(2, rows.map(\.maxLaneCount).max() ?? 2))
                let now = Date()
                let formatter = RelativeDateTimeFormatter()
                formatter.locale = lang.locale
                formatter.unitsStyle = .short
                var dates: [String: String] = [:]
                dates.reserveCapacity(updatedCommits.count)
                for commit in updatedCommits {
                    dates[commit.hash] = formatter.localizedString(for: commit.authorDate, relativeTo: now)
                }
                return (rows, maxLanes, dates)
            }.value

            commits = updatedCommits
            graphRows = computed.0
            maxLanesOverall = computed.1
            commitRelativeDates = computed.2
            commitRelativeDatesLanguage = lang
            hasMoreCommits = fetched.count == pageSize
            historyLoadedOnce = true

            // A jump completed while the log was loading. Do not replace it with the first row.
            if reset, historyJump == initialJump {
                if preserveSelection, locatedCommitOutsideGraph != nil { return }
                if preserveSelection {
                    if wasSelectingUncommitted && !changes.isEmpty {
                        selectUncommittedInHistory()
                    } else if let previousCommitHash,
                              let matching = commits.first(where: { $0.hash == previousCommitHash }) {
                        // Refresh commit metadata (e.g. moved branch/tag badges) without disrupting files/diff pane.
                        isSelectingUncommittedInHistory = false
                        selectedCommit = matching
                        if selectedCommitFiles.isEmpty {
                            selectCommit(matching)
                        }
                    } else if let first = commits.first {
                        selectCommit(first)
                    } else {
                        clearHistorySelection()
                    }
                } else if !changes.isEmpty && wasSelectingUncommitted {
                    selectUncommittedInHistory()
                } else if let first = commits.first {
                    selectCommit(first)
                } else {
                    clearHistorySelection()
                }
            }
        } catch {
            appStore?.showToast(L10n.t("加载历史失败：\(error.localizedDescription)", "Failed to load history: \(error.localizedDescription)"), isError: true)
        }
    }

    private func clearHistorySelection() {
        historyJump = nil
        isSelectingUncommittedInHistory = false
        clearInlineCommitComparisonState()
        commitSelectTask?.cancel()
        commitFileDiffTask?.cancel()
        commitTreeLoadTask?.cancel()
        treeFilePreviewTask?.cancel()
        selectedCommit = nil
        selectedCommitFiles = []
        selectedCommitFilePath = nil
        selectedCommitDiffFiles = []
    }

    func selectUncommittedInHistory() {
        historyJump = nil
        isSelectingUncommittedInHistory = true
        selectedCommit = nil
        clearInlineCommitComparisonState()
        commitSelectTask?.cancel()
        commitFileDiffTask?.cancel()
        commitTreeLoadTask?.cancel()
        treeFilePreviewTask?.cancel()
        if selectedFile == nil {
            autoSelectFirstFile()
        }
    }

    func selectCommit(_ commit: GitCommit) {
        historyJump = nil
        isSelectingUncommittedInHistory = false
        clearInlineCommitComparisonState()
        let commitChanged = selectedCommit?.hash != commit.hash
        selectedCommit = commit
        selectedCommitFilePath = nil
        selectedCommitDiffFiles = []
        commitSelectTask?.cancel()
        commitFileDiffTask?.cancel()
        if commitChanged {
            commitTreeLoadTask?.cancel()
            treeFilePreviewTask?.cancel()
            commitTreeEntries = []
            commitTreeRows = []
            loadedCommitTreeHash = nil
            selectedTreeFileEntry = nil
            selectedTreeFileContent = nil
            selectedTreeFileDiff = []
        }
        commitSelectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let files = try await GitService.commitFiles(at: self.repository.path, hash: commit.hash)
                guard !Task.isCancelled else { return }
                self.selectedCommitFiles = files
                if let first = files.first {
                    self.selectCommitFile(first.path)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.selectedCommitFiles = []
            }
        }
        if commitDetailFilesTab == .fullTree {
            loadCommitTree(for: commit.hash)
        }
    }

    func selectCommitFile(_ filePath: String) {
        guard let commit = selectedCommit else { return }
        selectedCommitFilePath = filePath
        let oldPath = selectedCommitFiles.first(where: { $0.path == filePath })?.oldPath
        commitFileDiffTask?.cancel()
        commitFileDiffTask = Task { [weak self] in
            guard let self else { return }
            do {
                let diff = try await GitService.commitFileDiff(
                    at: self.repository.path,
                    hash: commit.hash,
                    filePath: filePath,
                    oldPath: oldPath
                )
                guard !Task.isCancelled else { return }
                self.selectedCommitDiffFiles = diff
            } catch {
                guard !Task.isCancelled else { return }
                self.selectedCommitDiffFiles = []
            }
        }
    }

    // MARK: - File Inspection (History, Blame, Historical File Tree)

    func openFileHistory(path: String, revision: String? = nil) {
        activeFileInspector = FileInspectorRequest(
            mode: .history,
            filePath: path,
            initialRevision: revision
        )
    }

    func openFileBlame(path: String, revision: String? = nil) {
        activeFileInspector = FileInspectorRequest(
            mode: .blame,
            filePath: path,
            initialRevision: revision
        )
    }

    // MARK: - Revision Compare (Branches, Commits, Tags, Stashes, Working Tree)

    func openCompare(base: CompareEndpoint, target: CompareEndpoint, mode: CompareDiffMode = .twoDot) {
        activeCompareRequest = CompareRequest(base: base, target: target, mode: mode)
    }

    func openDefaultCompare() {
        let currentName = statusSummary.currentBranch
        if let currentBranch = localBranches.first(where: \.isCurrent) {
            if let upstream = currentBranch.upstream,
               let remoteBranch = remoteBranches.first(where: { $0.name == upstream }) {
                openCompare(base: .branch(remoteBranch), target: .branch(currentBranch), mode: .twoDot)
                return
            }
            if let mainLike = localBranches.first(where: { !$0.isCurrent && ($0.name == "main" || $0.name == "master") }) {
                openCompare(base: .branch(mainLike), target: .branch(currentBranch), mode: .threeDot)
                return
            }
            if let otherLocal = localBranches.first(where: { !$0.isCurrent }) {
                openCompare(base: .branch(otherLocal), target: .branch(currentBranch), mode: .threeDot)
                return
            }
        }
        if commits.count >= 2 {
            openCompare(base: .commit(commits[1]), target: .commit(commits[0]), mode: .twoDot)
        } else {
            openCompare(base: .head(branchName: currentName), target: .workingTree(), mode: .twoDot)
        }
    }

    func pinCompareBase(_ endpoint: CompareEndpoint) {
        pinnedCompareBase = endpoint
        appStore?.showToast(
            L10n.t("已设为对比基准：\(endpoint.displayName)", "Pinned compare base: \(endpoint.displayName)")
        )
    }

    func compareAgainstPinnedBase(_ target: CompareEndpoint, mode: CompareDiffMode = .twoDot) {
        guard let base = pinnedCompareBase else {
            pinCompareBase(target)
            return
        }
        openCompare(base: base, target: target, mode: mode)
    }

    private func clearInlineCommitComparisonState() {
        inlineCompareTask?.cancel()
        inlineCompareDiffTask?.cancel()
        comparedCommitBase = nil
        comparedCommitTarget = nil
        inlineCompareSummary = nil
        inlineCompareFilterText = ""
        inlineCompareSelectedFile = nil
        inlineCompareDiffFiles = []
        isLoadingInlineCompare = false
        isLoadingInlineCompareDiff = false
    }

    func toggleSecondCommitForComparison(_ commit: GitCommit) {
        historyJump = nil
        if let base = comparedCommitBase, let target = comparedCommitTarget {
            if commit.hash == base.hash {
                clearInlineCommitComparison(selecting: target)
                return
            }
            if commit.hash == target.hash {
                clearInlineCommitComparison(selecting: base)
                return
            }
            comparedCommitTarget = commit
            loadInlineCommitComparison()
            return
        }

        guard let anchor = selectedCommit else {
            selectCommit(commit)
            return
        }
        if anchor.hash == commit.hash {
            return
        }

        // Order older commit as Base, newer commit as Target
        let anchorIndex = commits.firstIndex(where: { $0.hash == anchor.hash })
        let commitIndex = commits.firstIndex(where: { $0.hash == commit.hash })
        if let ai = anchorIndex, let ci = commitIndex {
            if ai > ci {
                comparedCommitBase = anchor
                comparedCommitTarget = commit
            } else {
                comparedCommitBase = commit
                comparedCommitTarget = anchor
            }
        } else if anchor.authorDate <= commit.authorDate {
            comparedCommitBase = anchor
            comparedCommitTarget = commit
        } else {
            comparedCommitBase = commit
            comparedCommitTarget = anchor
        }

        isSelectingUncommittedInHistory = false
        commitSelectTask?.cancel()
        commitFileDiffTask?.cancel()
        commitTreeLoadTask?.cancel()
        treeFilePreviewTask?.cancel()
        loadInlineCommitComparison()
    }

    func swapInlineComparedCommits() {
        guard let base = comparedCommitBase, let target = comparedCommitTarget else { return }
        comparedCommitBase = target
        comparedCommitTarget = base
        loadInlineCommitComparison()
    }

    func clearInlineCommitComparison(selecting keep: GitCommit? = nil) {
        let fallback = keep ?? comparedCommitTarget ?? comparedCommitBase
        clearInlineCommitComparisonState()
        if let fallback {
            selectCommit(fallback)
        }
    }

    private func loadInlineCommitComparison() {
        inlineCompareTask?.cancel()
        inlineCompareDiffTask?.cancel()
        guard let base = comparedCommitBase, let target = comparedCommitTarget else { return }
        let repoPath = repository.path
        let baseEndpoint = CompareEndpoint.commit(base)
        let targetEndpoint = CompareEndpoint.commit(target)
        let prevPath = inlineCompareSelectedFile?.path

        isLoadingInlineCompare = true
        inlineCompareSummary = nil
        inlineCompareDiffFiles = []

        inlineCompareTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingInlineCompare = false }
            do {
                let result = try await GitService.compareSummary(
                    at: repoPath,
                    base: baseEndpoint,
                    target: targetEndpoint,
                    mode: .twoDot
                )
                guard !Task.isCancelled else { return }
                self.inlineCompareSummary = result
                if let prevPath, let match = result.files.first(where: { $0.path == prevPath }) {
                    self.selectInlineCompareFile(match)
                } else if let first = result.files.first {
                    self.selectInlineCompareFile(first)
                } else {
                    self.inlineCompareSelectedFile = nil
                    self.inlineCompareDiffFiles = []
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.inlineCompareSummary = CompareSummary(files: [], commitsAhead: [], commitsBehindCount: 0)
                self.inlineCompareSelectedFile = nil
                self.inlineCompareDiffFiles = []
            }
        }
    }

    func selectInlineCompareFile(_ file: CompareFileStat) {
        guard let base = comparedCommitBase, let target = comparedCommitTarget else { return }
        inlineCompareSelectedFile = file
        inlineCompareDiffTask?.cancel()
        let repoPath = repository.path
        isLoadingInlineCompareDiff = true
        inlineCompareDiffTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingInlineCompareDiff = false }
            do {
                let diff = try await GitService.compareFileDiff(
                    at: repoPath,
                    base: .commit(base),
                    target: .commit(target),
                    mode: .twoDot,
                    filePath: file.path,
                    oldPath: file.oldPath
                )
                guard !Task.isCancelled else { return }
                self.inlineCompareDiffFiles = diff
            } catch {
                guard !Task.isCancelled else { return }
                self.inlineCompareDiffFiles = []
            }
        }
    }

    func openInlineComparisonInSheet() {
        guard let base = comparedCommitBase, let target = comparedCommitTarget else { return }
        openCompare(base: .commit(base), target: .commit(target), mode: .twoDot)
    }

    func setCommitDetailFilesTab(_ tab: CommitDetailFilesTab) {
        commitDetailFilesTab = tab
        if tab == .fullTree, let hash = selectedCommit?.hash, loadedCommitTreeHash != hash {
            loadCommitTree(for: hash, selectingPath: selectedCommitFilePath)
        }
    }

    func loadCommitTree(for hash: String, selectingPath preferredPath: String? = nil) {
        commitTreeLoadTask?.cancel()
        treeFilePreviewTask?.cancel()
        isLoadingCommitTree = true
        let repoPath = repository.path
        commitTreeLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingCommitTree = false }
            do {
                let entries = try await GitService.commitTreeEntries(at: repoPath, hash: hash)
                guard !Task.isCancelled, self.selectedCommit?.hash == hash else { return }
                self.commitTreeEntries = entries
                self.loadedCommitTreeHash = hash
                self.rebuildCommitTreeRows()
                if let preferredPath,
                   let match = entries.first(where: { $0.path == preferredPath }) {
                    self.expandParentDirectories(for: match.path)
                    self.selectCommitTreeEntry(match)
                } else if let current = self.selectedTreeFileEntry,
                          let match = entries.first(where: { $0.path == current.path }) {
                    self.selectCommitTreeEntry(match)
                } else {
                    self.selectedTreeFileEntry = nil
                    self.selectedTreeFileContent = nil
                    self.selectedTreeFileDiff = []
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.commitTreeEntries = []
                self.commitTreeRows = []
                self.loadedCommitTreeHash = nil
            }
        }
    }

    private func rebuildCommitTreeRows() {
        commitTreeRows = FlatHistoricalTreeRow.buildAndFlatten(
            entries: commitTreeEntries,
            filterText: commitTreeFilterText,
            collapsedDirectories: collapsedCommitTreeDirs
        )
    }

    private func expandParentDirectories(for filePath: String) {
        var dir = (filePath as NSString).deletingLastPathComponent
        var changed = false
        while !dir.isEmpty && dir != "." && dir != "/" {
            if collapsedCommitTreeDirs.remove(dir) != nil {
                changed = true
            }
            let next = (dir as NSString).deletingLastPathComponent
            if next == dir { break }
            dir = next
        }
        if changed {
            rebuildCommitTreeRows()
        }
    }

    func toggleCommitTreeDirectory(_ fullPath: String) {
        if collapsedCommitTreeDirs.contains(fullPath) {
            collapsedCommitTreeDirs.remove(fullPath)
        } else {
            collapsedCommitTreeDirs.insert(fullPath)
        }
    }

    func expandAllCommitTreeDirs() {
        collapsedCommitTreeDirs.removeAll()
    }

    func collapseAllCommitTreeDirs() {
        var allDirs: Set<String> = []
        for entry in commitTreeEntries {
            var dir = (entry.path as NSString).deletingLastPathComponent
            while !dir.isEmpty && dir != "." && dir != "/" {
                allDirs.insert(dir)
                let next = (dir as NSString).deletingLastPathComponent
                if next == dir { break }
                dir = next
            }
        }
        collapsedCommitTreeDirs = allDirs
    }

    func selectCommitTreeEntry(_ entry: GitTreeEntry) {
        selectedTreeFileEntry = entry
        loadSelectedTreeFilePreview()
    }

    func setSelectedTreePreviewMode(_ mode: HistoricalFilePreviewMode) {
        selectedTreePreviewMode = mode
        loadSelectedTreeFilePreview()
    }

    private func loadSelectedTreeFilePreview() {
        treeFilePreviewTask?.cancel()
        guard let commit = selectedCommit, let entry = selectedTreeFileEntry else {
            selectedTreeFileContent = nil
            selectedTreeFileDiff = []
            isLoadingTreeFilePreview = false
            return
        }
        let repoPath = repository.path
        let hash = commit.hash
        let filePath = entry.path
        let mode = selectedTreePreviewMode
        isLoadingTreeFilePreview = true

        treeFilePreviewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingTreeFilePreview = false }
            do {
                switch mode {
                case .source:
                    let content = try await GitService.fileContent(
                        at: repoPath,
                        revision: hash,
                        filePath: filePath
                    )
                    guard !Task.isCancelled else { return }
                    self.selectedTreeFileContent = content
                case .diffWithWorkingTree:
                    let diff = try await GitService.fileDiffBetweenRevisions(
                        at: repoPath,
                        filePath: filePath,
                        oldRevision: hash,
                        oldFilePath: filePath,
                        newRevision: nil
                    )
                    guard !Task.isCancelled else { return }
                    self.selectedTreeFileDiff = diff
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.selectedTreeFileContent = nil
                self.selectedTreeFileDiff = []
            }
        }
    }

    func revealFileInCommitTree(_ path: String) {
        commitDetailFilesTab = .fullTree
        guard let hash = selectedCommit?.hash else { return }
        if loadedCommitTreeHash == hash {
            expandParentDirectories(for: path)
            if let match = commitTreeEntries.first(where: { $0.path == path }) {
                selectCommitTreeEntry(match)
            }
        } else {
            loadCommitTree(for: hash, selectingPath: path)
        }
    }

    func revealRelativePathInFinder(_ relativePath: String) {
        let fullURL = URL(fileURLWithPath: repository.path).appendingPathComponent(relativePath)
        if SSHGitRoute.matches(repository.path) {
            appStore?.activeSession.host?.onOpen?(URL(fileURLWithPath:SSHGitRoute.path(fullURL.path)))
            return
        }
        guard FileManager.default.fileExists(atPath: fullURL.path) else {
            appStore?.showToast(L10n.t("当前工作区中找不到该文件", "File not found in working tree"), isError: true)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([fullURL])
    }

    func restoreFileFromCommit(filePath: String, fromRevision revision: String, targetPath: String? = nil) async {
        let name = ((targetPath ?? filePath) as NSString).lastPathComponent
        await performAction(L10n.t("恢复「\(name)」", "Restore \"\(name)\"")) {
            try await GitService.restoreFile(
                at: self.repository.path,
                filePath: filePath,
                fromRevision: revision,
                targetPath: targetPath
            )
            await self.refreshStatusAndChanges()
        }
    }

    func exportHistoricalFile(revision: String, filePath: String) async {
        do {
            let data = try await GitService.fileContentData(
                at: repository.path,
                revision: revision,
                filePath: filePath
            )
            let fileName = (filePath as NSString).lastPathComponent
            let short = String(revision.prefix(7))
            let panel = NSSavePanel()
            panel.title = L10n.t("导出历史版本文件", "Export Historical File")
            let ext = (fileName as NSString).pathExtension
            let base = (fileName as NSString).deletingPathExtension
            panel.nameFieldStringValue = ext.isEmpty ? "\(fileName)-\(short)" : "\(base)-\(short).\(ext)"
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            guard panel.runModal() == .OK, let destinationURL = panel.url else { return }
            try data.write(to: destinationURL, options: .atomic)
            appStore?.showToast(
                L10n.t("已导出：\(destinationURL.lastPathComponent)", "Exported: \(destinationURL.lastPathComponent)")
            )
        } catch {
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func navigateToCommit(hash: String) async {
        guard !hash.isEmpty else { return }
        let request = UUID()
        navigationID = request
        activeFileInspector = nil
        selectedTab = .history
        await loadHistoryIfNeeded()
        guard navigationID == request, !Task.isCancelled else { return }
        do {
            let target: GitCommit?
            if let match = commits.first(where: { $0.hash.hasPrefix(hash) }) {
                target = match
            } else {
                target = try await GitService.commitInfo(at: repository.path, hash: hash)
            }
            guard navigationID == request, !Task.isCancelled, selectedTab == .history else { return }
            guard let target else {
                appStore?.showToast(L10n.t("未找到提交 \(hash.prefix(7))", "Commit \(hash.prefix(7)) not found"), isError: true)
                return
            }
            selectCommit(target)
            historyLayout.focus = .both
            historyJump = HistoryJump(hash: target.hash)
            appStore?.showToast(L10n.t("已定位到提交 \(target.shortHash)", "Jumped to commit \(target.shortHash)"))
        } catch {
            guard navigationID == request, !Task.isCancelled else { return }
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func cherryPick(_ hash: String) async {
        await performAction("Cherry-pick") {
            try await GitService.cherryPick(at: self.repository.path, hash: hash)
            await self.loadHistory(reset: true)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func revertCommit(_ hash: String) async {
        await performAction("Revert") {
            try await GitService.revertCommit(at: self.repository.path, hash: hash)
            await self.loadHistory(reset: true)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func resetToCommit(_ hash: String, mode: String) async {
        await performAction("Reset (\(mode))") {
            try await GitService.resetToCommit(at: self.repository.path, hash: hash, mode: mode)
            await self.loadHistory(reset: true)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func copyToClipboard(_ text: String, label: String = L10n.t("已复制", "Copied")) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appStore?.showToast(label)
    }

    // MARK: - Branches, Stashes, Tags, Remotes

    func loadBranchesAndMeta(force: Bool = false) async {
        if metaLoadedOnce && !force { return }
        async let b = GitService.branches(at: repository.path)
        async let t = GitService.tags(at: repository.path)
        async let s = GitService.stashes(at: repository.path)
        async let r = GitService.remotes(at: repository.path)
        async let w = GitService.worktrees(at: repository.path)

        branches = (try? await b) ?? []
        tags = (try? await t) ?? []
        stashes = (try? await s) ?? []
        remotes = (try? await r) ?? []
        if let fetchedWorktrees = try? await w {
            worktrees = fetchedWorktrees
            refreshWorktreeQuickStatuses()
        }
        metaLoadedOnce = true

        if let sel = selectedStash, let updated = stashes.first(where: { $0.ref == sel.ref }) {
            selectedStash = updated
        } else if let first = stashes.first {
            await selectStash(first)
        } else {
            selectedStash = nil
            selectedStashDiffFiles = []
        }
    }

    // MARK: - Worktrees

    func loadWorktrees() async {
        if let fetched = try? await GitService.worktrees(at: repository.path) {
            worktrees = fetched
            refreshWorktreeQuickStatuses()
        }
    }

    private func refreshWorktreeQuickStatuses() {
        worktreeStatusTask?.cancel()
        let targets = worktrees
            .filter { !$0.isPrunable && !$0.isBare && $0.existsOnDisk }
            .map { (path: $0.path, canonical: WorktreePathHelper.canonicalPath($0.path)) }
        guard !targets.isEmpty else { return }

        worktreeStatusTask = Task { [weak self] in
            var results: [String: (dirtyCount: Int, ahead: Int, behind: Int)] = [:]
            await withTaskGroup(of: (String, (Int, Int, Int)?).self) { group in
                for target in targets {
                    group.addTask {
                        let status = await GitService.worktreeQuickStatus(at: target.path)
                        return (target.canonical, status)
                    }
                }
                for await (canonical, status) in group {
                    if let status {
                        results[canonical] = status
                    }
                }
            }
            guard !Task.isCancelled, let self else { return }
            var updated = self.worktrees
            var changed = false
            for idx in updated.indices {
                let key = WorktreePathHelper.canonicalPath(updated[idx].path)
                if let status = results[key] {
                    if updated[idx].dirtyCount != status.dirtyCount
                        || updated[idx].aheadCount != status.ahead
                        || updated[idx].behindCount != status.behind {
                        updated[idx].dirtyCount = status.dirtyCount
                        updated[idx].aheadCount = status.ahead
                        updated[idx].behindCount = status.behind
                        changed = true
                    }
                }
            }
            if changed {
                self.worktrees = updated
            }
        }
    }

    @discardableResult
    func createWorktree(destinationPath: String, mode: WorktreeBranchMode, openAfterCreate: Bool) async -> Bool {
        let executionPath = mainWorktree?.path ?? repository.path
        let destinationPath = SSHGitRoute.route(executionPath)?.wrap(destinationPath) ?? destinationPath
        isBusy = true
        busyMessage = L10n.t("正在创建工作树...", "Creating worktree...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
            if !pendingWatcherKinds.isEmpty {
                Task { [weak self] in
                    await self?.drainPendingWatcherEvents()
                }
            }
        }
        do {
            try await GitService.addWorktree(at: executionPath, destinationPath: destinationPath, mode: mode)
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce {
                await loadHistory(reset: true, preserveSelection: true)
            }
            appStore?.showToast(L10n.t("已创建工作树", "Worktree created"))
            if openAfterCreate {
                let targetCanonical = WorktreePathHelper.canonicalPath(destinationPath)
                if let created = worktrees.first(where: { WorktreePathHelper.canonicalPath($0.path) == targetCanonical }) {
                    _ = await appStore?.openWorktree(created, from: repository, inNewWindow: false)
                }
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func removeWorktree(_ worktree: GitWorktree, force: Bool, deleteBranch: Bool) async {
        let host = appStore?.activeSession.host ?? appStore?.primarySession.host
        guard host?.canRelocate?(SSHGitRoute.path(worktree.path)) != false else {
            appStore?.showToast(L10n.t("请先关闭此工作树的编辑器窗口", "Close the editor for this worktree first."), isError:true)
            return
        }
        guard !worktree.isMain else {
            appStore?.showToast(L10n.t("无法移除主工作树", "Cannot remove the main worktree"), isError: true)
            return
        }
        let executionPath: String
        if worktree.isCurrent {
            guard let mainPath = mainWorktree?.path else {
                appStore?.showToast(L10n.t("未找到主工作树路径，无法安全移除当前工作树", "Main worktree path not found; cannot safely remove current worktree"), isError: true)
                return
            }
            executionPath = mainPath
        } else {
            executionPath = mainWorktree?.path ?? repository.path
        }

        isBusy = true
        busyMessage = L10n.t("正在移除工作树...", "Removing worktree...")
        errorMessage = nil
        defer {
            isBusy = false
            busyMessage = ""
        }

        if worktree.isCurrent {
            stopWatching()
        }

        do {
            // Git requires unlocking (or double --force) before removing a locked worktree.
            if force && worktree.isLocked {
                try await GitService.unlockWorktree(at: executionPath, worktreePath: worktree.path)
            }
            try await GitService.removeWorktree(at: executionPath, worktreePath: worktree.path, force: force)
            host?.didRelocate?(SSHGitRoute.path(worktree.path),nil)
            appStore?.removeLinkedWorktreeRecord(atPath: worktree.path, fallbackMainPath: executionPath)

            var branchKeptWarning: String?
            if deleteBranch, let branch = worktree.branch, !branch.isEmpty {
                do {
                    try await GitService.deleteBranch(at: executionPath, name: branch, force: force)
                } catch {
                    branchKeptWarning = L10n.t(
                        "已移除工作树，但分支 \(branch) 未合并而保留",
                        "Worktree removed, but branch \(branch) was kept because it is unmerged"
                    )
                }
            }

            if worktree.isCurrent {
                await appStore?.refreshWorktreesIfCached(atPath: executionPath)
            } else {
                await loadBranchesAndMeta(force: true)
                if historyLoadedOnce {
                    await loadHistory(reset: true, preserveSelection: true)
                }
            }

            if let warning = branchKeptWarning {
                appStore?.showToast(warning, isError: false)
            } else {
                appStore?.showToast(L10n.t("已移除工作树", "Worktree removed"))
            }
        } catch {
            if worktree.isCurrent {
                startWatchingIfNeeded()
            }
            errorMessage = error.localizedDescription
            appStore?.showToast(error.localizedDescription, isError: true)
        }
    }

    func lockWorktree(_ worktree: GitWorktree, reason: String?) async {
        let executionPath = mainWorktree?.path ?? repository.path
        await performAction(L10n.t("锁定工作树", "Lock worktree")) {
            try await GitService.lockWorktree(at: executionPath, worktreePath: worktree.path, reason: reason)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func unlockWorktree(_ worktree: GitWorktree) async {
        let executionPath = mainWorktree?.path ?? repository.path
        await performAction(L10n.t("解锁工作树", "Unlock worktree")) {
            try await GitService.unlockWorktree(at: executionPath, worktreePath: worktree.path)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func moveWorktree(_ worktree: GitWorktree, to newPath: String) async {
        let host = appStore?.activeSession.host ?? appStore?.primarySession.host
        guard host?.canRelocate?(SSHGitRoute.path(worktree.path)) != false else {
            appStore?.showToast(L10n.t("请先关闭此工作树的编辑器窗口", "Close the editor for this worktree first."), isError:true)
            return
        }
        guard !worktree.isMain else {
            appStore?.showToast(L10n.t("无法移动主工作树", "Cannot move the main worktree"), isError: true)
            return
        }
        let executionPath = mainWorktree?.path ?? repository.path
        await performAction(L10n.t("移动工作树", "Move worktree")) {
            try await GitService.moveWorktree(at: executionPath, fromPath: worktree.path, toPath: newPath)
            host?.didRelocate?(SSHGitRoute.path(worktree.path),SSHGitRoute.path(newPath))
            self.appStore?.updateWorktreePath(from: worktree.path, to: newPath)
            await self.loadBranchesAndMeta(force: true)
            await self.appStore?.refreshWorktreesIfCached(atPath: executionPath)
        }
    }

    func pruneWorktrees() async {
        let executionPath = mainWorktree?.path ?? repository.path
        let prunablePaths = worktrees.filter(\.isPrunable).map(\.path)
        await performAction(L10n.t("清理失效工作树", "Prune worktrees")) {
            try await GitService.pruneWorktrees(at: executionPath)
            for path in prunablePaths {
                self.appStore?.removeLinkedWorktreeRecord(atPath: path, fallbackMainPath: executionPath)
            }
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func checkoutBranch(_ name: String) async {
        await performAction(L10n.t("切换至 \(name)", "Checkout \(name)")) {
            try await GitService.checkoutBranch(at: self.repository.path, name: name)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func activateRemote(_ remote: GitBranch) async {
        guard !isBusy, remote.isRemote else { return }
        switch RemoteBranchRoute.resolve(remote, locals: localBranches, worktrees: worktreeByBranch) {
        case .create, .choose:
            openCreateBranchSheet(from: .remote(remote))
        case .current:
            appStore?.showToast(L10n.t("已在对应的本地分支", "Already on the tracking branch"))
        case .openWorktree(let tree):
            await appStore?.openWorktree(tree, from: repository)
        case .switchLocal(let local):
            if let error = await activateLocal(local) {
                errorMessage = error
                appStore?.showToast(error, isError: true)
            }
        }
    }

    func activateLocal(_ local: GitBranch) async -> String? {
        if local.isCurrent { return nil }
        if let tree = worktreeByBranch[local.localName] {
            await appStore?.openWorktree(tree, from: repository)
            return nil
        }
        return await performBranchAction(L10n.t("切换至 \(local.localName)", "Switch to \(local.localName)")) {
            try await GitRunner.shared.run(args: ["switch", "--no-guess", "--", local.localName], in: self.repository.path)
        }
    }

    func checkoutDetached(_ remote: GitBranch) async {
        await performAction(L10n.t("分离检出 \(remote.name)", "Detach at \(remote.name)")) {
            try await GitRunner.shared.run(args: ["checkout", "--detach", remote.fullRef], in: self.repository.path)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func openCreateBranchSheet(from source: BranchCreationSource = .current) {
        branchCreationSource = source
        showCreateBranchSheet = true
    }

    func performBranchAction(_ label: String, operation: @escaping () async throws -> Void) async -> String? {
        guard !isBusy else { return L10n.t("正在执行其他操作，请稍后重试。", "Another operation is in progress.") }
        var failure: String?
        await performAction(label, onFailure: { failure = BranchActionError.detail($0) }) {
            try await operation()
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
        return failure
    }

    func refreshBranchSource(remote: String, selected: GitBranch? = nil) async -> String? {
        guard !isBusy else { return L10n.t("正在执行其他操作，请稍后重试。", "Another operation is in progress.") }
        var failure: String?
        await performAction(L10n.t("抓取远程分支", "Fetch remote branches"), onFailure: {
            failure = BranchActionError.detail($0)
        }) {
            try await GitService.fetchBranchSource(at: self.repository.path, remote: remote, selected: selected)
            await self.loadBranchesAndMeta(force: true)
        }
        return failure
    }

    func createBranch(name: String, source: BranchCreationSource, checkout: Bool, track: Bool = true) async -> String? {
        await performBranchAction(L10n.t("创建分支 \(name)", "Create branch \(name)")) {
            try await GitService.createBranch(at: self.repository.path, name: name, source: source, checkout: checkout, track: track)
        }
    }

    func deleteBranch(_ name: String, force: Bool = false) async {
        await performAction(L10n.t("删除分支 \(name)", "Delete branch \(name)")) {
            try await GitService.deleteBranch(at: self.repository.path, name: name, force: force)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func mergeBranch(_ name: String) async {
        await performAction(L10n.t("合并分支 \(name)", "Merge branch \(name)")) {
            try await GitService.mergeBranch(at: self.repository.path, name: name)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func cleanMergedBranches() async {
        do {
            let merged = try await GitService.mergedLocalBranches(at: repository.path)
            guard !merged.isEmpty else {
                appStore?.showToast(L10n.t("没有可清理的已合并分支", "No merged branches to clean up"))
                return
            }
            for branch in merged {
                try? await GitService.deleteBranch(at: repository.path, name: branch, force: false)
            }
            await loadBranchesAndMeta(force: true)
            if historyLoadedOnce { await loadHistory(reset: true) }
            appStore?.showToast(L10n.t("已清理 \(merged.count) 个已合并分支", "Cleaned up \(merged.count) merged branches"))
        } catch {
            appStore?.showToast(L10n.t("清理失败：\(error.localizedDescription)", "Cleanup failed: \(error.localizedDescription)"), isError: true)
        }
    }

    func saveStash(message: String, includeUntracked: Bool) async {
        await performAction(L10n.t("保存贮藏", "Save stash")) {
            try await GitService.saveStash(at: self.repository.path, message: message, includeUntracked: includeUntracked)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func selectStash(_ stash: GitStash) async {
        selectedStash = stash
        selectedStashDiffFiles = (try? await GitService.stashDiff(at: repository.path, ref: stash.ref)) ?? []
    }

    func applyStash(_ stash: GitStash) async {
        await performAction(L10n.t("应用贮藏", "Apply stash")) {
            try await GitService.applyStash(at: self.repository.path, ref: stash.ref)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func popStash(_ stash: GitStash) async {
        await performAction(L10n.t("弹出贮藏", "Pop stash")) {
            try await GitService.popStash(at: self.repository.path, ref: stash.ref)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func dropStash(_ stash: GitStash) async {
        await performAction(L10n.t("删除贮藏", "Drop stash")) {
            try await GitService.dropStash(at: self.repository.path, ref: stash.ref)
            await self.loadBranchesAndMeta(force: true)
        }
    }

    func createTag(name: String, target: String?, message: String?) async {
        await performAction(L10n.t("创建标签 \(name)", "Create tag \(name)")) {
            try await GitService.createTag(at: self.repository.path, name: name, target: target, message: message)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func deleteTag(_ name: String) async {
        await performAction(L10n.t("删除标签 \(name)", "Delete tag \(name)")) {
            try await GitService.deleteTag(at: self.repository.path, name: name)
            await self.loadBranchesAndMeta(force: true)
            if self.historyLoadedOnce { await self.loadHistory(reset: true) }
        }
    }

    func pushTag(_ name: String) async {
        await performAction(L10n.t("推送标签 \(name)", "Push tag \(name)")) {
            try await GitService.pushTag(at: self.repository.path, name: name)
        }
    }

    // MARK: - Single-Repo Stats

    func loadStats(force: Bool = false) async {
        if isLoadingStats { return }
        if !force && repoStats != nil { return }
        isLoadingStats = true
        defer { isLoadingStats = false }
        repoStats = await StatsService.loadSingleRepoStats(for: repository)
    }
}
