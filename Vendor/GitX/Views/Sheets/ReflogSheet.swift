import Observation
import SwiftUI

private enum ReflogActionFilter: String, CaseIterable, Identifiable {
    case all
    case commit
    case reset
    case rebase
    case checkout
    case merge

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .all: return lang.t("全部", "All")
        case .commit: return lang.t("提交", "Commit")
        case .reset: return lang.t("重置", "Reset")
        case .rebase: return lang.t("变基", "Rebase")
        case .checkout: return lang.t("切换", "Checkout")
        case .merge: return lang.t("合并", "Merge")
        }
    }

    func matches(_ kind: GitReflogActionKind) -> Bool {
        switch self {
        case .all: return true
        case .commit: return kind == .commit || kind == .amend
        case .reset: return kind == .reset
        case .rebase: return kind == .rebase
        case .checkout: return kind == .checkout
        case .merge: return kind == .merge
        }
    }
}

private struct ReflogDateGroup: Identifiable {
    let id: String
    let title: String
    let entries: [GitReflogEntry]
}

@Observable
@MainActor
private final class ReflogSheetViewModel {
    let repoPath: String
    var selectedRef: String = "HEAD"
    var actionFilter: ReflogActionFilter = .all
    var searchText: String = ""

    var entries: [GitReflogEntry] = []
    var isLoading: Bool = false
    var hasMore: Bool = false
    var selectedEntry: GitReflogEntry? = nil

    var commitFiles: [CommitFileStat] = []
    var selectedFilePath: String? = nil
    var diffFiles: [DiffFile] = []
    var isLoadingFiles: Bool = false
    var isLoadingDiff: Bool = false

    private let pageSize = 150
    private var loadTask: Task<Void, Never>?
    private var filesTask: Task<Void, Never>?
    private var diffTask: Task<Void, Never>?

    init(repoPath: String) {
        self.repoPath = repoPath
    }

    func cancelTasks() {
        loadTask?.cancel()
        filesTask?.cancel()
        diffTask?.cancel()
    }

    var filteredEntries: [GitReflogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { entry in
            guard actionFilter.matches(entry.actionKind) else { return false }
            guard !query.isEmpty else { return true }
            return entry.message.lowercased().contains(query)
                || entry.commitSubject.lowercased().contains(query)
                || entry.hash.lowercased().contains(query)
                || entry.shortHash.lowercased().contains(query)
                || entry.selector.lowercased().contains(query)
                || entry.authorName.lowercased().contains(query)
        }
    }

    func groupedEntries(in lang: AppLanguage) -> [ReflogDateGroup] {
        let calendar = Calendar.current
        var today: [GitReflogEntry] = []
        var yesterday: [GitReflogEntry] = []
        var earlier: [GitReflogEntry] = []

        for entry in filteredEntries {
            if calendar.isDateInToday(entry.actionDate) {
                today.append(entry)
            } else if calendar.isDateInYesterday(entry.actionDate) {
                yesterday.append(entry)
            } else {
                earlier.append(entry)
            }
        }

        var groups: [ReflogDateGroup] = []
        if !today.isEmpty {
            groups.append(ReflogDateGroup(id: "today", title: lang.t("今天", "Today"), entries: today))
        }
        if !yesterday.isEmpty {
            groups.append(ReflogDateGroup(id: "yesterday", title: lang.t("昨天", "Yesterday"), entries: yesterday))
        }
        if !earlier.isEmpty {
            groups.append(ReflogDateGroup(id: "earlier", title: lang.t("更早", "Earlier"), entries: earlier))
        }
        return groups
    }

    func load(reset: Bool = true) {
        loadTask?.cancel()
        let path = repoPath
        let ref = selectedRef
        let skip = reset ? 0 : entries.count
        let limit = pageSize
        isLoading = true

        loadTask = Task { @MainActor [weak self] in
            let fetched = (try? await GitService.reflog(at: path, ref: ref, limit: limit, skip: skip)) ?? []
            guard !Task.isCancelled, let self else { return }
            if reset {
                self.entries = fetched
            } else {
                self.entries.append(contentsOf: fetched)
            }
            self.hasMore = fetched.count >= limit
            self.isLoading = false

            if reset {
                if let current = self.selectedEntry,
                   let refreshed = self.entries.first(where: { $0.id == current.id }) {
                    self.select(refreshed)
                } else if let first = self.filteredEntries.first ?? self.entries.first {
                    self.select(first)
                } else {
                    self.selectedEntry = nil
                    self.commitFiles = []
                    self.diffFiles = []
                    self.selectedFilePath = nil
                }
            }
        }
    }

    func select(_ entry: GitReflogEntry) {
        selectedEntry = entry
        filesTask?.cancel()
        diffTask?.cancel()
        commitFiles = []
        diffFiles = []
        selectedFilePath = nil
        isLoadingFiles = true

        let path = repoPath
        let hash = entry.hash
        filesTask = Task { @MainActor [weak self] in
            let files = (try? await GitService.commitFiles(at: path, hash: hash)) ?? []
            guard !Task.isCancelled, let self else { return }
            self.commitFiles = files
            self.isLoadingFiles = false
            if let first = files.first {
                self.selectFile(first)
            }
        }
    }

    func selectFile(_ file: CommitFileStat) {
        guard let entry = selectedEntry else { return }
        selectedFilePath = file.path
        diffTask?.cancel()
        isLoadingDiff = true

        let path = repoPath
        let hash = entry.hash
        diffTask = Task { @MainActor [weak self] in
            let diffs = (try? await GitService.commitFileDiff(
                at: path,
                hash: hash,
                filePath: file.path,
                oldPath: file.oldPath
            )) ?? []
            guard !Task.isCancelled, let self else { return }
            self.diffFiles = diffs
            self.isLoadingDiff = false
        }
    }
}

struct ReflogSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var vm: ReflogSheetViewModel
    @State private var recoverTarget: GitReflogEntry? = nil
    @State private var recoverBranchName: String = ""
    @State private var recoverCheckout: Bool = true
    @State private var recoverError: String? = nil
    @State private var isRecovering: Bool = false
    @State private var confirmDialog: GlassConfirmDialogData? = nil

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    init(model: RepositoryWorkspaceModel) {
        self.model = model
        _vm = State(initialValue: ReflogSheetViewModel(repoPath: model.repository.path))
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassHairlineDivider()

            filterBar
            GlassHairlineDivider()

            GlassSplitView(
                axis: .horizontal,
                sizing: .fixedFirst(defaultSize: 390, maxFirst: 520),
                minFirst: 300,
                minSecond: 460,
                spacing: 12,
                accentColor: GitXTheme.accentColor(for: model.repository.accentIndex)
            ) {
                timelinePane
            } second: {
                detailPane
            }
            .padding(14)
        }
        .frame(minWidth: 940, idealWidth: 1140, minHeight: 580, idealHeight: 720)
        .background(GitXTheme.canvasBackground(scheme: scheme))
        .onAppear { vm.load(reset: true) }
        .onDisappear { vm.cancelTasks() }
        .sheet(item: $recoverTarget) { entry in
            recoverBranchSheet(for: entry)
        }
        .sheet(item: $confirmDialog) { data in
            GlassConfirmSheet(data: data)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.2.circlepath")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(hex: 0x8B5CF6))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(lang.t("操作历史与恢复 (Reflog)", "Operation History & Recovery (Reflog)"))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text(lang.t("找回误删分支、Reset 或 Rebase 后丢失的历史提交", "Recover commits orphaned by reset, rebase, amend, or deleted branches"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // Reference picker
            GlassDropdown {
                Button("HEAD") {
                    vm.selectedRef = "HEAD"
                    vm.load(reset: true)
                }
                .glassMenuSelected(vm.selectedRef == "HEAD")

                if !model.localBranches.isEmpty {
                    Divider()
                    GlassMenuSection(lang.t("本地分支", "Local Branches")) {
                        ForEach(model.localBranches) { branch in
                            Button(branch.name) {
                                vm.selectedRef = branch.name
                                vm.load(reset: true)
                            }
                            .glassMenuSelected(vm.selectedRef == branch.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                    Text(vm.selectedRef)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
                .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }
            }
            .fixedSize()

            GlassCircleIconButton(
                symbol: "arrow.clockwise",
                size: 28,
                iconSize: 11.5,
                help: lang.t("刷新", "Refresh")
            ) {
                vm.load(reset: true)
            }

            Button(lang.t("关闭", "Close")) { dismiss() }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            GlassPillSegmentedControl(
                options: ReflogActionFilter.allCases,
                selection: $vm.actionFilter,
                label: { $0.title(in: lang) },
                size: .compact
            )
            .fixedSize()

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(lang.t("搜索操作、提交或 Hash...", "Search action, commit, or hash..."), text: $vm.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(minWidth: 140, maxWidth: 260)
                if !vm.searchText.isEmpty {
                    Button { vm.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
            .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var timelinePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(lang.t("Reflog 仅包含仍存在的提交，无法恢复已丢弃的未提交改动。", "Reflog covers existing commits only; discarded uncommitted edits cannot be restored here."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.6))

            GlassHairlineDivider()

            let groups = vm.groupedEntries(in: lang)
            if vm.isLoading && vm.entries.isEmpty {
                ProgressView(lang.t("加载操作历史...", "Loading reflog..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if groups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("没有匹配的 Reflog 记录", "No matching reflog entries"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.entries) { entry in
                                    reflogRow(entry, isTodayOrYesterday: group.id != "earlier")
                                }
                            } header: {
                                HStack {
                                    Text(group.title)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(group.entries.count)")
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(.ultraThinMaterial)
                            }
                        }

                        if vm.hasMore {
                            Button {
                                vm.load(reset: false)
                            } label: {
                                HStack(spacing: 6) {
                                    if vm.isLoading { ProgressView().controlSize(.mini) }
                                    Text(lang.t("加载更多记录...", "Load More Entries..."))
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(GitXTheme.accentColor(for: model.repository.accentIndex))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .glassCard(cornerRadius: 16, padding: 0)
    }

    private func reflogRow(_ entry: GitReflogEntry, isTodayOrYesterday: Bool) -> some View {
        let isSelected = vm.selectedEntry?.id == entry.id
        let tint = Color(hex: entry.actionKind.tintHex)
        let timeStr = (isTodayOrYesterday ? Self.timeFormatter : Self.dateTimeFormatter).string(from: entry.actionDate)

        return Button {
            vm.select(entry)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: entry.actionKind.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: Circle())
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.actionKind.title(in: lang))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(tint.opacity(0.12), in: Capsule())

                        Text(entry.selector)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(timeStr)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }

                    Text(entry.detailText)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 6) {
                        Text(entry.shortHash)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if !entry.commitSubject.isEmpty && entry.commitSubject != entry.detailText {
                            Text("· \(entry.commitSubject)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if !entry.refs.isEmpty {
                            Text(entry.refs.first!.name)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x3B82F6))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color(hex: 0x3B82F6).opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                isSelected ? GitXTheme.accentColor(for: model.repository.accentIndex).opacity(scheme == .dark ? 0.22 : 0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var detailPane: some View {
        Group {
            if let entry = vm.selectedEntry {
                VStack(spacing: 12) {
                    // Summary + Recovery Actions Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(entry.selector)
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color(hex: 0x8B5CF6))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color(hex: 0x8B5CF6).opacity(0.13), in: Capsule())
                                    Text(entry.hash)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                    Button {
                                        model.copyToClipboard(entry.hash, label: lang.t("已复制 \(entry.shortHash)", "Copied \(entry.shortHash)"))
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(lang.t("复制完整 Hash", "Copy Full Hash"))
                                }

                                Text(entry.commitSubject.isEmpty ? entry.message : entry.commitSubject)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .lineLimit(2)

                                HStack(spacing: 10) {
                                    Label(entry.authorName.isEmpty ? "-" : entry.authorName, systemImage: "person")
                                    Label(Self.dateTimeFormatter.string(from: entry.actionDate), systemImage: "clock")
                                    Text(entry.actionTitle)
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        // Action Bar
                        HStack(spacing: 7) {
                            Button {
                                recoverBranchName = "recover/\(entry.shortHash)"
                                recoverCheckout = true
                                recoverError = nil
                                recoverTarget = entry
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.uturn.up.circle.fill")
                                        .font(.system(size: 11.5))
                                    Text(lang.t("创建恢复分支…", "Recover as Branch…"))
                                }
                            }
                            .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .compact))

                            Button {
                                dismiss()
                                model.openCompare(
                                    base: .commit(entry.toCommit()),
                                    target: .head(branchName: model.statusSummary.currentBranch),
                                    mode: .twoDot
                                )
                            } label: {
                                Label(lang.t("与 HEAD 对比", "Compare vs HEAD"), systemImage: "arrow.left.arrow.right")
                            }
                            .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                            Button {
                                Task {
                                    await model.cherryPick(entry.hash)
                                    dismiss()
                                }
                            } label: {
                                Label("Cherry-pick", systemImage: "arrowshape.turn.up.right")
                            }
                            .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                            GlassDropdown {
                                Button(lang.t("Soft (保留暂存区和工作区)", "Soft (keep index and working tree)"), systemImage: "square.3.layers.3d") {
                                    confirmReset(entry: entry, mode: "--soft")
                                }
                                Button(lang.t("Mixed (保留工作区)", "Mixed (keep working tree)"), systemImage: "square.2.layers.3d") {
                                    confirmReset(entry: entry, mode: "--mixed")
                                }
                                Button(lang.t("Hard (丢弃所有未提交改动)", "Hard (discard all uncommitted changes)"), systemImage: "exclamationmark.triangle", role: .destructive) {
                                    confirmReset(entry: entry, mode: "--hard")
                                }
                                Divider()
                                Button(lang.t("检出此提交 (Detached HEAD)", "Checkout (Detached HEAD)"), systemImage: "arrow.down.to.line") {
                                    Task {
                                        await model.checkoutBranch(entry.hash)
                                        dismiss()
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(lang.t("重置到此状态", "Reset Here"))
                                        .font(.system(size: 11.5, weight: .medium))
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule())
                                .overlay { Capsule().strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }
                            }
                            .fixedSize()

                            Spacer()

                            GlassCircleIconButton(
                                symbol: "scope",
                                size: 26,
                                iconSize: 11,
                                help: lang.t("在提交历史中定位", "Locate in History")
                            ) {
                                dismiss()
                                Task { await model.navigateToCommit(hash: entry.hash) }
                            }
                        }
                    }
                    .glassCard(cornerRadius: 14, padding: 12)

                    // Files + Diff Preview
                    GlassSplitView(
                        axis: .horizontal,
                        sizing: .fixedFirst(defaultSize: 220, maxFirst: 320),
                        minFirst: 160,
                        minSecond: 260,
                        spacing: 10,
                        accentColor: GitXTheme.accentColor(for: model.repository.accentIndex)
                    ) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text(lang.t("变更文件", "Changed Files"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(vm.commitFiles.count)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            GlassHairlineDivider()

                            if vm.isLoadingFiles {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if vm.commitFiles.isEmpty {
                                Text(lang.t("无文件变更", "No file changes"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 1) {
                                        ForEach(vm.commitFiles) { file in
                                            let isSelected = vm.selectedFilePath == file.path
                                            Button {
                                                vm.selectFile(file)
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Text(file.status)
                                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                        .foregroundStyle(statusColor(file.status))
                                                        .frame(width: 14)
                                                    Text((file.path as NSString).lastPathComponent)
                                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                    Spacer(minLength: 2)
                                                    if file.additions > 0 {
                                                        Text("+\(file.additions)")
                                                            .font(.system(size: 9.5, design: .monospaced))
                                                            .foregroundStyle(Color(hex: 0x10B981))
                                                    }
                                                    if file.deletions > 0 {
                                                        Text("-\(file.deletions)")
                                                            .font(.system(size: 9.5, design: .monospaced))
                                                            .foregroundStyle(Color(hex: 0xEF4444))
                                                    }
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5.5)
                                                .background(
                                                    isSelected ? GitXTheme.accentColor(for: model.repository.accentIndex).opacity(scheme == .dark ? 0.22 : 0.12) : Color.clear,
                                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                )
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .help(file.path)
                                        }
                                    }
                                    .padding(4)
                                }
                            }
                        }
                        .glassCard(cornerRadius: 14, padding: 0)
                    } second: {
                        DiffView(
                            files: vm.diffFiles,
                            isLoading: vm.isLoadingDiff,
                            headerTitle: vm.selectedFilePath,
                            mode: .readOnly,
                            imageSource: {
                                guard let entry = vm.selectedEntry,
                                      let path = vm.selectedFilePath else { return nil }
                                let stat = vm.commitFiles.first { $0.path == path }
                                return ImageDiffSource.forCommitFile(
                                    repoPath: model.repository.path,
                                    commitHash: entry.hash,
                                    filePath: path,
                                    oldPath: stat?.oldPath,
                                    status: stat?.status
                                )
                            }()
                        )
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("选择左侧任意操作记录以预览和恢复", "Select a reflog entry on the left to inspect and recover"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(cornerRadius: 16, padding: 20)
            }
        }
    }

    private func recoverBranchSheet(for entry: GitReflogEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(GitXTheme.accentColor(for: model.repository.accentIndex))
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("创建恢复分支", "Create Recovery Branch"))
                        .font(.system(size: 15, weight: .bold))
                    Text("\(entry.shortHash) · \(entry.commitSubject)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(lang.t("新分支名称", "New Branch Name"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("recover/\(entry.shortHash)", text: $recoverBranchName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1) }
            }

            Toggle(lang.t("创建后立即切换到该分支", "Checkout branch after creating"), isOn: $recoverCheckout)
                .font(.system(size: 12))

            if let recoverError {
                Text(recoverError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(hex: 0xEF4444))
            }

            HStack {
                Spacer()
                Button(lang.t("取消", "Cancel")) {
                    recoverTarget = nil
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .medium))

                Button(lang.t("创建恢复分支", "Recover Branch")) {
                    let name = recoverBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
                    isRecovering = true
                    recoverError = nil
                    Task {
                        let error = await model.recoverFromReflog(
                            branchName: name,
                            commitHash: entry.hash,
                            checkout: recoverCheckout
                        )
                        isRecovering = false
                        if let error {
                            recoverError = error
                        } else {
                            recoverTarget = nil
                            dismiss()
                        }
                    }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .medium))
                .disabled(isRecovering || recoverBranchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(GitXTheme.canvasBackground(scheme: scheme))
    }

    private func confirmReset(entry: GitReflogEntry, mode: String) {
        let hard = mode == "--hard"
        confirmDialog = GlassConfirmDialogData(
            title: lang.t("确认重置到此状态 (\(mode))？", "Confirm Reset (\(mode))?"),
            subtitle: "\(entry.selector) · \(entry.shortHash)",
            message: hard
                ? lang.t("Hard Reset 会丢弃工作区与暂存区中的所有未提交改动！", "Hard reset discards all uncommitted changes in the working tree and index!")
                : lang.t("将当前分支指针移动到所选 Reflog 对应的提交。", "Move the current branch pointer to the selected reflog commit."),
            confirmTitle: lang.t("确认重置", "Confirm Reset"),
            isDestructive: hard
        ) {
            Task {
                await model.resetToCommit(entry.hash, mode: mode)
                dismiss()
            }
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status.prefix(1) {
        case "A": return Color(hex: 0x10B981)
        case "D": return Color(hex: 0xEF4444)
        case "R": return Color(hex: 0x8B5CF6)
        default: return Color(hex: 0xF59E0B)
        }
    }
}
