import SwiftUI

struct BranchDraft {
    enum Kind: CaseIterable, Identifiable {
        case current, remote, commit
        var id: Self { self }
        func title(_ lang: AppLanguage) -> String {
            switch self {
            case .current: return lang.t("当前分支", "Current")
            case .remote: return lang.t("远程分支", "Remote")
            case .commit: return lang.t("指定提交", "Commit")
            }
        }
    }

    var kind: Kind = .current
    var name = ""
    var remote = ""
    var ref = ""
    var commit = ""
    var fetchBeforeCreating = false
    var track = true
    var checkout = true
    private var suggestion = ""

    init(_ source: BranchCreationSource) {
        switch source {
        case .current: break
        case .commit(let hash):
            kind = .commit
            commit = hash
        case .remote(let branch):
            kind = .remote
            select(branch)
        }
    }

    mutating func select(_ branch: GitBranch) {
        remote = branch.remoteName ?? ""
        ref = branch.fullRef
        if name.isEmpty || name == suggestion { name = branch.remoteBranchName }
        suggestion = branch.remoteBranchName
    }

    mutating func changeRemote(_ value: String) {
        guard value != remote else { return }
        remote = value
        ref = ""
        if name == suggestion { name = "" }
        suggestion = ""
    }
}

struct CreateBranchSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var draft: BranchDraft
    @State private var isSubmitting = false
    @State private var validatedName: String?
    @State private var validationMessage: String?
    @State private var failure: String?
    @State private var resolvedCommit: GitCommit?
    @State private var resolvedInput = ""
    @State private var commitError: String?
    @State private var contentHeight: CGFloat = 260
    @State private var lastFetch: Date?
    @State private var recent: [GitCommit] = []

    init(model: RepositoryWorkspaceModel) {
        self.model = model
        _draft = State(initialValue: BranchDraft(model.branchCreationSource))
    }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var input: String { draft.commit.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selectedRemote: GitBranch? {
        model.remoteBranches.first { $0.fullRef == draft.ref && $0.remoteName == draft.remote }
    }
    private var source: BranchCreationSource? {
        switch draft.kind {
        case .current: return .current
        case .remote: return selectedRemote.map(BranchCreationSource.remote)
        case .commit:
            guard input == resolvedInput, let resolvedCommit else { return nil }
            return .commit(resolvedCommit.hash)
        }
    }

    var body: some View {
        GlassSheetContainer(accentIndex: model.repository.accentIndex) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "arrow.triangle.branch", accentIndex: model.repository.accentIndex)
                VStack(alignment: .leading, spacing: 3) {
                    Text(lang.t("新建分支", "New Branch")).font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(model.repository.name).foregroundStyle(.secondary).font(.callout).lineLimit(1)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    fields.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: min(contentHeight, failure == nil ? 410 : 340))
                .scrollBounceBehavior(.basedOnSize)
                if let failure {
                    Text(failure).font(.callout).foregroundStyle(.red).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).help(failure)
                }
            }
        } footer: {
            HStack {
                if isSubmitting { ProgressView().controlSize(.small) }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("创建分支", "Create Branch")) { submit() }
                    .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .regular))
                    .disabled(!canSubmit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 492)
        .disabled(isSubmitting)
        .interactiveDismissDisabled(isSubmitting)
        .task {
            lastFetch = GitService.lastFetchDate(at: model.repository.path)
            await model.loadBranchesAndMeta(force: true)
            if draft.remote.isEmpty {
                draft.remote = model.remotes.first(where: { $0.name == "origin" })?.name ?? model.remotes.first?.name ?? ""
            }
        }
        .task(id: name) { await validateName() }
        .task(id: draft.kind == .commit ? input : nil) { await resolveCommit() }
        .onChange(of: draft.kind) { failure = nil }
        .onChange(of: draft.commit) { failure = nil }
        .onChange(of: draft.checkout) { failure = nil }
        .onChange(of: draft.track) { failure = nil }
        .onChange(of: draft.fetchBeforeCreating) { failure = nil }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassPillSegmentedControl(options: BranchDraft.Kind.allCases, selection: $draft.kind,
                                      label: { $0.title(lang) }, fullWidth: true)
            switch draft.kind {
            case .current:
                Label(model.statusSummary.currentBranch, systemImage: "arrow.triangle.branch")
                    .font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                if let head = model.localBranches.first(where: { $0.isCurrent }) {
                    preview(head.lastCommitHash, head.lastCommitSubject)
                }
            case .remote:
                remoteFields
            case .commit:
                commitFields
            }

            GlassFieldRow(label: lang.t("本地分支名称", "Local Branch Name")) {
                TextField(lang.t("例如：feat/stats-panel", "e.g. feat/stats-panel"), text: $draft.name)
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .glassInputField(minHeight: 34).onSubmit { submit() }
            }
            if let message = validationMessage {
                Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if draft.kind == .remote, let selectedRemote {
                ExistingTrackingBranches(model: model, remote: selectedRemote, name: $draft.name,
                                         submitting: $isSubmitting, failure: $failure)
            }
            GlassHairlineDivider()
            HStack {
                if draft.kind == .remote {
                    Toggle(lang.t("跟踪远程分支", "Track remote"), isOn: $draft.track)
                }
                Spacer()
                Toggle(lang.t("创建后立即切换", "Switch after creating"), isOn: $draft.checkout)
            }
            .font(.callout).toggleStyle(.switch).controlSize(.small)
            .tint(GitXTheme.accentColor(for: model.repository.accentIndex))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    @ViewBuilder private var remoteFields: some View {
        Picker(lang.t("远程仓库", "Remote"), selection: Binding(
            get: { draft.remote }, set: { draft.changeRemote($0); failure = nil }
        )) {
            if !model.remotes.contains(where: { $0.name == draft.remote }) {
                Text(draft.remote.isEmpty ? lang.t("未配置远程仓库", "No remote") : draft.remote).tag(draft.remote)
            }
            ForEach(model.remotes) { Text($0.name).tag($0.name) }
        }
        .pickerStyle(.menu)
        HStack(spacing: 8) {
            if let lastFetch {
                Text(lang.t("仓库最近抓取", "Last repo fetch")) + Text(" ") + Text(lastFetch, style: .relative)
            } else {
                Text(lang.t("暂无抓取记录", "No fetch recorded"))
            }
            Spacer()
            Button {
                guard !isSubmitting else { return }
                isSubmitting = true
                Task {
                    failure = await model.refreshBranchSource(remote: draft.remote)
                    if failure == nil { lastFetch = GitService.lastFetchDate(at: model.repository.path) }
                    isSubmitting = false
                }
            } label: {
                Label(lang.t("刷新分支", "Fetch branches"), systemImage: "arrow.clockwise")
            }
            .disabled(draft.remote.isEmpty || model.isBusy)
            .buttonStyle(.link)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        BranchSearchPicker(
            title: selectedRemote?.remoteBranchName ?? lang.t("搜索远程分支…", "Search remote branches…"),
            entries: model.remoteBranches.filter { $0.remoteName == draft.remote },
            text: { $0.remoteBranchName },
            detail: { "\($0.lastCommitHash)  \($0.lastCommitSubject)" }
        ) { branch in
            draft.select(branch)
            failure = nil
        }
        if let selectedRemote {
            preview(selectedRemote.lastCommitHash, selectedRemote.lastCommitSubject)
            Toggle(lang.t("创建前抓取此分支的最新提交", "Fetch latest tip before creating"), isOn: $draft.fetchBeforeCreating)
                .font(.callout).controlSize(.small)
        } else if !draft.ref.isEmpty {
            Text(lang.t("所选分支已失效，请重新选择。", "Branch unavailable. Select again.")).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var commitFields: some View {
        HStack {
            TextField(lang.t("输入提交哈希", "Commit hash"), text: $draft.commit)
                .textFieldStyle(.plain).font(.system(.callout, design: .monospaced)).glassInputField()
            BranchSearchPicker(title: lang.t("最近提交", "Recent commits"), entries: recent,
                               text: { $0.shortHash }, detail: { $0.subject }) { draft.commit = $0.hash }
                .frame(width: 154)
        }
        .task {
            if recent.isEmpty { recent = (try? await GitService.commitLog(at: model.repository.path, limit: 100)) ?? [] }
        }
        if let commitError {
            Text(commitError).font(.caption).foregroundStyle(.orange)
        } else if let resolvedCommit, input == resolvedInput {
            preview(resolvedCommit.shortHash, resolvedCommit.subject)
        }
    }

    private func preview(_ hash: String, _ subject: String) -> some View {
        HStack {
            Text(hash).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            Text(subject).font(.callout).lineLimit(1).truncationMode(.tail).help(subject)
        }
    }

    private func validateName() async {
        let value = name
        validatedName = nil
        validationMessage = nil
        failure = nil
        guard !value.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            try await GitService.validateBranchName(at: model.repository.path, name: value, branches: model.branches)
            if !Task.isCancelled { validatedName = value }
        } catch {
            if !Task.isCancelled { validationMessage = BranchActionError.detail(error) }
        }
    }

    private func resolveCommit() async {
        let value = input
        resolvedCommit = nil
        commitError = nil
        guard draft.kind == .commit, !value.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            let commit = try await GitService.branchStartCommit(at: model.repository.path, input: value)
            if !Task.isCancelled {
                resolvedInput = value
                resolvedCommit = commit
            }
        } catch {
            if !Task.isCancelled { commitError = BranchActionError.detail(error) }
        }
    }

    private var canSubmit: Bool {
        !name.isEmpty && name == validatedName && source != nil && !isSubmitting && !model.isBusy
    }

    private func submit() {
        guard canSubmit, let source else { return }
        isSubmitting = true
        failure = nil
        Task {
            defer { isSubmitting = false }
            var start = source
            if case .remote(let branch) = source, draft.fetchBeforeCreating {
                failure = await model.refreshBranchSource(remote: draft.remote, selected: branch)
                guard failure == nil else { return }
                lastFetch = GitService.lastFetchDate(at: model.repository.path)
                guard let refreshed = selectedRemote, refreshed.fullRef == branch.fullRef else {
                    failure = lang.t("所选分支已失效，请重新选择。", "Branch unavailable. Select again.")
                    return
                }
                start = .remote(refreshed)
            }
            failure = await model.createBranch(name: name, source: start, checkout: draft.checkout, track: draft.track)
            if failure == nil { dismiss() }
        }
    }
}

private struct BranchSearchPicker<Item: Identifiable>: View {
    let title: String
    let entries: [Item]
    let text: (Item) -> String
    let detail: (Item) -> String
    let select: (Item) -> Void
    @Environment(\.appLanguage) private var lang
    @State private var open = false
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            query = ""
            open = true
        } label: {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Image(systemName: "chevron.down").font(.caption)
            }.glassInputField()
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open) {
            VStack(spacing: 8) {
                TextField(lang.t("搜索名称或提交…", "Search names or commits…"), text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .modifier(GlassMenuSearchField(focused: searching))
                let matches = entries.filter {
                    query.isEmpty || text($0).localizedCaseInsensitiveContains(query) || detail($0).localizedCaseInsensitiveContains(query)
                }
                if matches.isEmpty {
                    Text(lang.t("没有匹配结果", "No matches")).foregroundStyle(.secondary).padding()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(matches) { item in
                                Button {
                                    select(item)
                                    open = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(text(item)).font(.callout.bold()).lineLimit(1).truncationMode(.middle)
                                        Text(detail(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }.frame(height: min(236, CGFloat(matches.count) * 50))
                }
            }
            .frame(width: 354).padding(12).glassPopoverSurface().onAppear { searching = true }
        }
    }
}
