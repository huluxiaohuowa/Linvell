import SwiftUI
import UniformTypeIdentifiers

struct InteractiveRebaseSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let request: InteractiveRebaseRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var snapshot: InteractiveRebaseSnapshot?
    @State private var originalEntries: [InteractiveRebaseEntry] = []
    @State private var entries: [InteractiveRebaseEntry] = []
    @State private var expandedSquashIDs: Set<String> = []
    @State private var autoStash: Bool = false
    @State private var isLoading: Bool = true
    @State private var isRunning: Bool = false
    @State private var errorMessage: String? = nil
    @State private var draggingID: String? = nil
    @State private var dropTargetID: String? = nil

    private var validationError: String? {
        guard !entries.isEmpty else { return nil }
        return GitService.validateInteractiveRebaseEntries(entries)
    }

    private var firstActiveID: String? {
        entries.first(where: { $0.action != .drop })?.id
    }

    private var hasDirtyChanges: Bool {
        !model.changes.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassHairlineDivider()

            summaryStrip
            GlassHairlineDivider()

            mainContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            GlassHairlineDivider()
            footerBar
        }
        .frame(minWidth: 780, idealWidth: 920, minHeight: 540, idealHeight: 660)
        .background(GitXTheme.canvasBackground(scheme: scheme))
        .task {
            autoStash = hasDirtyChanges
            await loadCommits()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.swap")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(hex: 0x8B5CF6))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(lang.t("交互式变基 (Interactive Rebase)", "Interactive Rebase"))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                HStack(spacing: 6) {
                    Text(lang.t("基于", "Onto"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(request.baseDisplayName)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(Color(hex: 0x8B5CF6).opacity(0.13), in: Capsule())
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(lang.t("当前分支 \(model.statusSummary.currentBranch)", "Current: \(model.statusSummary.currentBranch)"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(lang.t("关闭", "Close")) { dismiss() }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                .disabled(isRunning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var summaryStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(lang.t(
                "按从上到下顺序依次应用提交。可拖拽或用上下箭头排序；Squash / Fixup 会合并到上方最近的保留提交。",
                "Commits apply top-to-bottom. Drag or use arrows to reorder; Squash/Fixup meld into the previous kept commit."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                ForEach(InteractiveRebaseAction.allCases) { action in
                    let count = entries.filter { $0.action == action }.count
                    if count > 0 {
                        let tint = Color(hex: action.tintHex)
                        Text("\(action.shortLabel) \(count)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.13), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.5))
    }

    private var mainContent: some View {
        Group {
            if isLoading {
                ProgressView(lang.t("正在读取提交序列...", "Loading commits..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("没有可重放的非合并提交", "No non-merge commits to replay"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(lang.t(
                        "当前分支与基准「\(request.baseDisplayName)」之间没有需要整理的提交。",
                        "There are no commits to reorganize between \"\(request.baseDisplayName)\" and HEAD."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            entryRow(index: index, entry: entry)
                                .draggable(entry.id) {
                                    HStack(spacing: 6) {
                                        Text(entry.commit.shortHash)
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        Text(entry.commit.subject)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                                    .onAppear { draggingID = entry.id }
                                }
                                .dropDestination(for: String.self) { items, _ in
                                    guard let sourceID = items.first,
                                          sourceID != entry.id,
                                          let fromIndex = entries.firstIndex(where: { $0.id == sourceID }),
                                          let toIndex = entries.firstIndex(where: { $0.id == entry.id }) else {
                                        draggingID = nil
                                        dropTargetID = nil
                                        return false
                                    }
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                        let moved = entries.remove(at: fromIndex)
                                        entries.insert(moved, at: toIndex)
                                    }
                                    draggingID = nil
                                    dropTargetID = nil
                                    return true
                                } isTargeted: { targeted in
                                    if targeted {
                                        dropTargetID = entry.id
                                    } else if dropTargetID == entry.id {
                                        dropTargetID = nil
                                    }
                                }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func entryRow(index: Int, entry: InteractiveRebaseEntry) -> some View {
        let tint = Color(hex: entry.action.tintHex)
        let isDrop = entry.action == .drop
        let isFirstKept = entry.id == firstActiveID
        let isDropTarget = dropTargetID == entry.id
        let isSquashExpanded = entry.action == .squash && expandedSquashIDs.contains(entry.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                // Index + Drag Handle
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text("\(index + 1)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(width: 18, alignment: .trailing)
                }

                // Action Picker
                GlassDropdown {
                    ForEach(InteractiveRebaseAction.allCases) { action in
                        let disallowed = isFirstKept && action.meldsIntoPrevious
                        Button {
                            updateAction(at: index, to: action)
                        } label: {
                            HStack {
                                Label(action.title(in: lang), systemImage: action.icon)
                                Spacer()
                                if disallowed {
                                    Text(lang.t("首条不可用", "N/A on first"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .disabled(disallowed)
                        .glassMenuSelected(entry.action == action)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: entry.action.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(entry.action.shortLabel)
                            .font(.system(size: 11.5, weight: .bold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .frame(width: 98, height: 26)
                    .background(tint.opacity(0.14), in: Capsule())
                    .overlay { Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 1) }
                }
                .fixedSize()

                // Hash
                Text(entry.commit.shortHash)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .leading)

                // Subject
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(entry.commit.subject)
                        .font(.system(size: 12.5, weight: .medium))
                        .strikethrough(isDrop, color: Color(hex: 0xEF4444).opacity(0.75))
                        .foregroundStyle(isDrop ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: 6) {
                        Text(entry.commit.authorName)
                        Text("·")
                        Text(DateDisplay.relativeString(from: entry.commit.authorDate, language: lang))
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                // Squash custom message toggle
                if entry.action == .squash {
                    Button {
                        if expandedSquashIDs.contains(entry.id) {
                            expandedSquashIDs.remove(entry.id)
                        } else {
                            if entries[index].customMessage == nil {
                                entries[index].customMessage = suggestedSquashMessage(endingAt: index)
                            }
                            expandedSquashIDs.insert(entry.id)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isSquashExpanded ? "chevron.up" : "text.bubble")
                                .font(.system(size: 10))
                            Text(lang.t("合并信息", "Message"))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(Color(hex: 0x8B5CF6))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(hex: 0x8B5CF6).opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(lang.t("自定义合并后的提交信息（默认由 Git 自动拼接）", "Customize squashed commit message"))
                }

                // Move up/down buttons
                HStack(spacing: 2) {
                    GlassCircleIconButton(
                        symbol: "chevron.up",
                        size: 24,
                        iconSize: 10,
                        help: lang.t("上移（更早执行）", "Move Up")
                    ) {
                        moveEntry(from: index, to: index - 1)
                    }
                    .disabled(index == 0)

                    GlassCircleIconButton(
                        symbol: "chevron.down",
                        size: 24,
                        iconSize: 10,
                        help: lang.t("下移（更晚执行）", "Move Down")
                    ) {
                        moveEntry(from: index, to: index + 1)
                    }
                    .disabled(index == entries.count - 1)
                }
            }

            // Reword inline editor
            if entry.action == .reword {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lang.t("新提交信息（将替换原提交信息）", "New commit message"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x3B82F6))
                    TextEditor(text: Binding(
                        get: { entries[index].customMessage ?? entry.originalFullMessage },
                        set: { entries[index].customMessage = $0 }
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 54, maxHeight: 110)
                    .padding(6)
                    .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(hex: 0x3B82F6).opacity(0.32), lineWidth: 1)
                    }
                }
                .padding(.leading, 38)
            }

            // Optional Squash merged message editor
            if isSquashExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(lang.t("合并后的最终提交信息", "Combined commit message"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x8B5CF6))
                        Spacer()
                        Button(lang.t("恢复自动拼接", "Use Default")) {
                            entries[index].customMessage = nil
                            expandedSquashIDs.remove(entry.id)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    }
                    TextEditor(text: Binding(
                        get: { entries[index].customMessage ?? "" },
                        set: { entries[index].customMessage = $0 }
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 60, maxHeight: 120)
                    .padding(6)
                    .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(hex: 0x8B5CF6).opacity(0.32), lineWidth: 1)
                    }
                }
                .padding(.leading, 38)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .opacity(isDrop ? 0.62 : 1.0)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.75))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTarget ? Color(hex: 0x8B5CF6) : GitXTheme.cardBorder(scheme: scheme),
                    lineWidth: isDropTarget ? 2 : 1
                )
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if let err = validationError ?? errorMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                        Text(err)
                            .font(.system(size: 11.5))
                            .lineLimit(2)
                    }
                    .foregroundStyle(Color(hex: 0xEF4444))
                } else if hasDirtyChanges {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 10.5))
                        Text(lang.t(
                            "检测到 \(model.changes.count) 个未提交改动，建议开启 --autostash。",
                            "\(model.changes.count) uncommitted change(s) detected. --autostash is recommended."
                        ))
                        .font(.system(size: 11))
                    }
                    .foregroundStyle(Color(hex: 0xF59E0B))
                }

                Toggle(lang.t("自动贮藏并恢复未提交更改 (--autostash)", "Auto-stash and restore uncommitted changes (--autostash)"), isOn: $autoStash)
                    .font(.system(size: 11.5))
            }

            Spacer(minLength: 10)

            Button(lang.t("重置", "Reset")) {
                entries = originalEntries
                expandedSquashIDs.removeAll()
                errorMessage = nil
            }
            .buttonStyle(GlassSecondaryButtonStyle(size: .medium))
            .disabled(isRunning || entries == originalEntries)

            Button(lang.t("取消", "Cancel")) { dismiss() }
                .buttonStyle(GlassSecondaryButtonStyle(size: .medium))
                .disabled(isRunning)

            Button {
                startRebase()
            } label: {
                HStack(spacing: 6) {
                    if isRunning { ProgressView().controlSize(.mini) }
                    Text(lang.t("开始变基 (\(entries.count))", "Start Rebase (\(entries.count))"))
                }
            }
            .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .medium))
            .disabled(isRunning || isLoading || entries.isEmpty || validationError != nil)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func loadCommits() async {
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await GitService.interactiveRebaseCommits(
                at: model.repository.path, baseRef: request.baseRef, isRoot: request.isRootRebase
            )
            snapshot = loaded.snapshot
            originalEntries = loaded.commits.map { InteractiveRebaseEntry(commit: $0) }
            entries = originalEntries
        } catch {
            snapshot = nil
            entries = []
            originalEntries = []
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func updateAction(at index: Int, to action: InteractiveRebaseAction) {
        guard entries.indices.contains(index) else { return }
        entries[index].action = action
        if action == .reword && entries[index].customMessage == nil {
            entries[index].customMessage = entries[index].originalFullMessage
        } else if action != .reword && action != .squash {
            entries[index].customMessage = nil
            expandedSquashIDs.remove(entries[index].id)
        }
    }

    private func moveEntry(from source: Int, to destination: Int) {
        guard entries.indices.contains(source), entries.indices.contains(destination), source != destination else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
            let moved = entries.remove(at: source)
            entries.insert(moved, at: destination)
        }
    }

    private func suggestedSquashMessage(endingAt index: Int) -> String {
        guard entries.indices.contains(index) else { return "" }
        var groupStart = index
        while groupStart > 0 && entries[groupStart].action != .pick && entries[groupStart].action != .reword && entries[groupStart].action != .edit {
            groupStart -= 1
        }
        var parts: [String] = []
        for i in groupStart...index {
            let e = entries[i]
            if e.action == .drop || e.action == .fixup { continue }
            let text = e.effectiveMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
        }
        return parts.joined(separator: "\n\n")
    }

    private func startRebase() {
        guard let snapshot else { return }
        let plan = InteractiveRebasePlan(snapshot: snapshot, entries: entries, autoStash: autoStash)
        isRunning = true
        errorMessage = nil
        Task {
            let outcome = await model.executeInteractiveRebase(plan: plan)
            isRunning = false
            if let error = outcome {
                errorMessage = error
            } else {
                dismiss()
            }
        }
    }
}
