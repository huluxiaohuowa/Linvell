import SwiftUI

struct ConflictResolverView: View {
    @Bindable var model: RepositoryWorkspaceModel
    let file: GitFileChange

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var editingBlockId: Int? = nil
    @State private var editingDraft: String = ""
    @State private var expandedContextIds: Set<String> = []
    @State private var expandedBaseBlockIds: Set<Int> = []
    @State private var peekOriginalBlockIds: Set<Int> = []

    private var conflictKind: GitConflictKind {
        file.conflictKind ?? .bothModified
    }

    private var isRebase: Bool {
        model.operationInProgress?.isRebase ?? false
    }

    private var oursTitle: String {
        model.operationInProgress?.oursTitle(in: lang) ?? lang.t("当前 (HEAD)", "Current (HEAD)")
    }

    private var theirsTitle: String {
        model.operationInProgress?.theirsTitle(in: lang) ?? lang.t("传入分支", "Incoming")
    }

    private var conflictFile: ParsedConflictFile? {
        guard let current = model.activeConflictFile, current.path == file.path else { return nil }
        return current
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassHairlineDivider()

            if model.isLoadingConflict && conflictFile == nil {
                ProgressView(lang.t("正在解析冲突...", "Parsing conflicts..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if conflictKind.isDeleteModify {
                wholeFileDecisionView(
                    icon: "doc.badge.ellipsis",
                    tint: Color(hex: 0xEF4444),
                    title: lang.t("删除 / 修改冲突", "Delete / Modify Conflict"),
                    subtitle: conflictKind.description(in: lang, isRebase: isRebase)
                )
            } else if let parsed = conflictFile {
                if !parsed.existsOnDisk {
                    wholeFileDecisionView(
                        icon: "doc.badge.questionmark",
                        tint: Color(hex: 0xF59E0B),
                        title: lang.t("本地工作区中文件不存在", "File Missing on Disk"),
                        subtitle: conflictKind.description(in: lang, isRebase: isRebase)
                    )
                } else if parsed.isBinary {
                    wholeFileDecisionView(
                        icon: "doc.zipper",
                        tint: Color(hex: 0x8B5CF6),
                        title: lang.t("二进制文件冲突", "Binary File Conflict"),
                        subtitle: lang.t("二进制文件无法按文本块合并，请选择保留哪一侧的版本。", "Binary files cannot be merged line-by-line. Choose which version to keep.")
                    )
                } else if parsed.totalConflictCount == 0 {
                    alreadyCleanedView
                } else {
                    textBlocksBody(parsed)
                    GlassHairlineDivider()
                    footerBar(parsed)
                }
            } else {
                ProgressView(lang.t("正在加载文件...", "Loading file..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .glassCard(cornerRadius: 16, padding: 0)
        .onAppear {
            if conflictFile == nil {
                model.loadConflictFile(for: file, force: true)
            }
        }
        .onChange(of: file.path) { _, _ in
            editingBlockId = nil
            editingDraft = ""
            expandedContextIds = []
            expandedBaseBlockIds = []
            peekOriginalBlockIds = []
            model.loadConflictFile(for: file, force: true)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text("!")
                .font(.system(size: 10.5, weight: .black, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .background(Color(hex: 0xEF4444), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

            Text(file.path)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)

            StatusBadgePill(
                text: conflictFile?.isBinary == true ? lang.t("二进制", "Binary") : conflictKind.code,
                tint: conflictFile?.isBinary == true ? Color(hex: 0x8B5CF6) : Color(hex: 0xEF4444)
            )

            if let parsed = conflictFile, !parsed.isBinary, parsed.totalConflictCount > 0 {
                StatusBadgePill(
                    text: lang.t(
                        "已解决 \(parsed.resolvedConflictCount) / \(parsed.totalConflictCount)",
                        "Resolved \(parsed.resolvedConflictCount) / \(parsed.totalConflictCount)"
                    ),
                    tint: parsed.allResolved ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B),
                    filled: parsed.allResolved
                )
            }

            Spacer(minLength: 6)

            GlassCircleIconButton(
                symbol: "arrow.clockwise",
                size: 26,
                iconSize: 11,
                help: lang.t("从磁盘重新读取文件", "Reload from Disk")
            ) {
                editingBlockId = nil
                model.loadConflictFile(for: file, force: true)
            }

            Button {
                model.openSourceFile(file)
            } label: {
                Label(lang.t("打开源文件", "Open File"), systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Delete/Modify & Binary Decision Card

    private func wholeFileDecisionView(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String
    ) -> some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(scheme == .dark ? 0.22 : 0.12))
                    .frame(width: 56, height: 56)
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 10) {
                if conflictKind.hasOursVersion {
                    Button(lang.t("保留\(oursTitle)", "Keep \(oursTitle)")) {
                        Task { await model.resolveWholeFileConflict(file, strategy: .ours) }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0x3B82F6), size: .regular))
                    .disabled(model.isBusy)
                }

                if conflictKind.hasTheirsVersion {
                    Button(lang.t("采用\(theirsTitle)", "Use \(theirsTitle)")) {
                        Task { await model.resolveWholeFileConflict(file, strategy: .theirs) }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0x8B5CF6), size: .regular))
                    .disabled(model.isBusy)
                }

                Button(lang.t("删除此文件", "Delete File")) {
                    Task { await model.resolveWholeFileConflict(file, strategy: .delete) }
                }
                .buttonStyle(GlassDestructiveButtonStyle(filled: true, size: .regular))
                .disabled(model.isBusy)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Externally Resolved Card

    private var alreadyCleanedView: some View {
        VStack(spacing: 15) {
            ZStack {
                Circle()
                    .fill(Color(hex: 0x10B981).opacity(scheme == .dark ? 0.22 : 0.13))
                    .frame(width: 54, height: 54)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color(hex: 0x10B981))
            }

            VStack(spacing: 5) {
                Text(lang.t("未检测到残留冲突标记", "No Conflict Markers Found"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text(lang.t("文件似乎已在外部编辑器中清理完成，点击下方按钮将其暂存并标记为已解决。", "This file looks clean. Stage it to mark the conflict resolved."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 10) {
                Button(lang.t("重新检测", "Re-check")) {
                    model.loadConflictFile(for: file, force: true)
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .regular))

                Button(lang.t("标记为已解决并暂存", "Mark Resolved & Stage")) {
                    Task { await model.markConflictedFileResolved(file) }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 3, size: .regular))
                .disabled(model.isBusy)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Text Conflict Blocks

    private func textBlocksBody(_ parsed: ParsedConflictFile) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if isRebase {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: 0xF59E0B))
                        Text(lang.t(
                            "当前处于变基 (Rebase) 阶段：HEAD 表示目标分支，传入方才是你正在重放的提交。",
                            "During Rebase, HEAD is the target base branch and Incoming is your replayed commit."
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.88))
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

                ForEach(parsed.segments) { segment in
                    switch segment {
                    case let .context(id, startLine, lines):
                        contextBlockView(id: id, startLine: startLine, lines: lines)
                    case let .conflict(block):
                        conflictBlockCard(block)
                    }
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func contextBlockView(id: String, startLine: Int, lines: [String]) -> some View {
        let shouldFold = lines.count > 12 && !expandedContextIds.contains(id)
        let leadingCount = shouldFold ? 3 : lines.count
        let trailingCount = shouldFold ? 3 : 0
        let hiddenCount = max(0, lines.count - leadingCount - trailingCount)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<leadingCount, id: \.self) { offset in
                codeLineRow(lineNumber: startLine + offset, text: lines[offset])
            }
            if shouldFold && hiddenCount > 0 {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        _ = expandedContextIds.insert(id)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 11))
                        Text(lang.t("展开中间 \(hiddenCount) 行上下文", "Show \(hiddenCount) unchanged lines"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.65))
                }
                .buttonStyle(.plain)

                ForEach((lines.count - trailingCount)..<lines.count, id: \.self) { offset in
                    codeLineRow(lineNumber: startLine + offset, text: lines[offset])
                }
            }
        }
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(GitXTheme.subtleFill(scheme: scheme).opacity(scheme == .dark ? 0.25 : 0.35))
        }
    }

    private func codeLineRow(lineNumber: Int, text: String, tint: Color? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(lineNumber)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 36, alignment: .trailing)
            Text(text.isEmpty ? " " : text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 1.5)
        .background(tint ?? Color.clear)
    }

    private func conflictBlockCard(_ block: ConflictBlock) -> some View {
        let isEditing = editingBlockId == block.id
        let isPeekingOriginal = peekOriginalBlockIds.contains(block.id)
        let borderColor: Color = isEditing
            ? Color(hex: 0x3B82F6)
            : (block.isResolved ? Color(hex: 0x10B981) : Color(hex: 0xEF4444))

        return VStack(alignment: .leading, spacing: 0) {
            // Card toolbar
            HStack(spacing: 6) {
                Text("#\(block.id)")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(borderColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(borderColor.opacity(0.14), in: Capsule())

                Text(statusLabel(for: block.choice))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(block.isResolved ? Color(hex: 0x10B981) : Color.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !isEditing {
                    actionChip(
                        title: lang.t("保留当前", "Accept Ours"),
                        tint: Color(hex: 0x3B82F6),
                        isActive: block.choice == .ours
                    ) {
                        model.setConflictChoice(.ours, forBlockId: block.id)
                        peekOriginalBlockIds.remove(block.id)
                    }

                    actionChip(
                        title: lang.t("采用传入", "Accept Theirs"),
                        tint: Color(hex: 0x8B5CF6),
                        isActive: block.choice == .theirs
                    ) {
                        model.setConflictChoice(.theirs, forBlockId: block.id)
                        peekOriginalBlockIds.remove(block.id)
                    }

                    GlassDropdown {
                        Button(lang.t("当前在前 + 传入在后", "Ours then Theirs"), systemImage: "arrow.down") {
                            model.setConflictChoice(.bothOursFirst, forBlockId: block.id)
                            peekOriginalBlockIds.remove(block.id)
                        }
                        .glassMenuSelected(block.choice == .bothOursFirst)
                        Button(lang.t("传入在前 + 当前在后", "Theirs then Ours"), systemImage: "arrow.up") {
                            model.setConflictChoice(.bothTheirsFirst, forBlockId: block.id)
                            peekOriginalBlockIds.remove(block.id)
                        }
                        .glassMenuSelected(block.choice == .bothTheirsFirst)
                    } label: {
                        HStack(spacing: 3) {
                            Text(lang.t("保留双方", "Both"))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            (block.choice == .bothOursFirst || block.choice == .bothTheirsFirst)
                                ? Color.white
                                : Color(hex: 0x0EA5E9)
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            (block.choice == .bothOursFirst || block.choice == .bothTheirsFirst)
                                ? Color(hex: 0x0EA5E9)
                                : Color(hex: 0x0EA5E9).opacity(0.13),
                            in: Capsule()
                        )
                    }
                    .fixedSize()

                    actionChip(
                        title: lang.t("微调", "Edit"),
                        tint: Color(hex: 0xF59E0B),
                        isActive: {
                            if case .custom = block.choice { return true }
                            return false
                        }()
                    ) {
                        editingDraft = block.defaultEditText()
                        editingBlockId = block.id
                    }

                    if block.isResolved {
                        GlassCircleIconButton(
                            symbol: isPeekingOriginal ? "eye.slash" : "eye",
                            size: 22,
                            iconSize: 9.5,
                            help: lang.t("对比原始双方内容", "Compare Original Sides")
                        ) {
                            if isPeekingOriginal {
                                peekOriginalBlockIds.remove(block.id)
                            } else {
                                peekOriginalBlockIds.insert(block.id)
                            }
                        }

                        GlassCircleIconButton(
                            symbol: "arrow.counterclockwise",
                            size: 22,
                            iconSize: 9.5,
                            help: lang.t("重置此冲突块", "Reset Block")
                        ) {
                            model.setConflictChoice(.unresolved, forBlockId: block.id)
                            peekOriginalBlockIds.remove(block.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(borderColor.opacity(scheme == .dark ? 0.14 : 0.08))

            GlassHairlineDivider()

            if isEditing {
                inlineEditorView(for: block)
            } else if block.isResolved && !isPeekingOriginal {
                resolvedPreview(for: block)
            } else {
                originalSidesView(for: block)
            }
        }
        .background(GitXTheme.cardSurface(scheme: scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor.opacity(0.45), lineWidth: 1.2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func originalSidesView(for block: ConflictBlock) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Ours section
            sideHeader(
                title: "\(oursTitle) · \(block.oursLabel)",
                tint: Color(hex: 0x3B82F6),
                lineCount: block.oursLines.count
            )
            linesContainer(
                lines: block.oursLines,
                tint: Color(hex: 0x3B82F6).opacity(scheme == .dark ? 0.16 : 0.09)
            )

            // Optional diff3 base section
            if let baseLines = block.baseLines {
                let isBaseOpen = expandedBaseBlockIds.contains(block.id)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if isBaseOpen {
                            _ = expandedBaseBlockIds.remove(block.id)
                        } else {
                            _ = expandedBaseBlockIds.insert(block.id)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isBaseOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(lang.t("共同祖先 (Base) · \(baseLines.count) 行", "Common Ancestor (Base) · \(baseLines.count) lines"))
                            .font(.system(size: 10.5, weight: .semibold))
                        if let baseLabel = block.baseLabel, !baseLabel.isEmpty {
                            Text(baseLabel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(GitXTheme.subtleFill(scheme: scheme).opacity(0.8))
                }
                .buttonStyle(.plain)

                if isBaseOpen {
                    linesContainer(
                        lines: baseLines,
                        tint: GitXTheme.subtleFill(scheme: scheme).opacity(0.5)
                    )
                }
            }

            // Theirs section
            sideHeader(
                title: "\(theirsTitle) · \(block.theirsLabel)",
                tint: Color(hex: 0x8B5CF6),
                lineCount: block.theirsLines.count
            )
            linesContainer(
                lines: block.theirsLines,
                tint: Color(hex: 0x8B5CF6).opacity(scheme == .dark ? 0.16 : 0.09)
            )
        }
    }

    private func sideHeader(title: String, tint: Color, lineCount: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(lang.t("\(lineCount) 行", "\(lineCount) line(s)"))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(tint.opacity(scheme == .dark ? 0.10 : 0.06))
    }

    private func linesContainer(lines: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text(lang.t("（空内容 / 删除此段）", "(empty / removed)"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                    codeLineRow(lineNumber: idx + 1, text: line)
                }
            }
        }
        .padding(.vertical, 3)
        .background(tint)
    }

    private func resolvedPreview(for block: ConflictBlock) -> some View {
        let lines = block.resolvedLines() ?? []
        return VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text(lang.t("（已选择清空此段内容）", "(empty result)"))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                    codeLineRow(lineNumber: idx + 1, text: line)
                }
            }
        }
        .padding(.vertical, 4)
        .background(Color(hex: 0x10B981).opacity(scheme == .dark ? 0.13 : 0.08))
    }

    private func inlineEditorView(for block: ConflictBlock) -> some View {
        let hasMarkers = ConflictParser.containsConflictMarkers(editingDraft)
        return VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $editingDraft)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 96, maxHeight: 240)
                .glassFieldSurface(cornerRadius: 8, border: hasMarkers ? Color(hex: 0xEF4444).opacity(0.6) : nil)

            if hasMarkers {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: 0xEF4444))
                    Text(lang.t("检测到冲突标记（<<<<<<< / ======= / >>>>>>>），请清理后再应用", "Conflict markers detected; remove them before applying"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: 0xEF4444))
                }
            }

            HStack(spacing: 8) {
                Button(lang.t("填充当前", "Fill Ours")) {
                    editingDraft = block.oursLines.joined(separator: "\n")
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                Button(lang.t("填充传入", "Fill Theirs")) {
                    editingDraft = block.theirsLines.joined(separator: "\n")
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                Spacer()

                Button(lang.t("取消", "Cancel")) {
                    editingBlockId = nil
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                Button(lang.t("应用修改", "Apply Edit")) {
                    model.setConflictChoice(.custom(editingDraft), forBlockId: block.id)
                    peekOriginalBlockIds.remove(block.id)
                    editingBlockId = nil
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 1, size: .compact))
                .disabled(hasMarkers)
            }
        }
        .padding(10)
    }

    private func actionChip(title: String, tint: Color, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(isActive ? tint : tint.opacity(0.13), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func statusLabel(for choice: ConflictResolutionChoice) -> String {
        switch choice {
        case .unresolved: return lang.t("待选择", "Unresolved")
        case .ours: return lang.t("已选：保留当前", "Selected: Ours")
        case .theirs: return lang.t("已选：采用传入", "Selected: Theirs")
        case .bothOursFirst: return lang.t("已选：双方（当前在前）", "Selected: Both (Ours first)")
        case .bothTheirsFirst: return lang.t("已选：双方（传入在前）", "Selected: Both (Theirs first)")
        case .custom: return lang.t("已选：自定义微调", "Selected: Custom Edit")
        }
    }

    // MARK: - Footer

    private func footerBar(_ parsed: ParsedConflictFile) -> some View {
        HStack(spacing: 8) {
            if !parsed.allResolved {
                Button(lang.t("全部保留当前", "All Ours")) {
                    model.resolveAllConflictBlocks(with: .ours)
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))

                Button(lang.t("全部采用传入", "All Theirs")) {
                    model.resolveAllConflictBlocks(with: .theirs)
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
            } else {
                Label(
                    lang.t("全部冲突块已选择完毕", "All conflict blocks resolved"),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(hex: 0x10B981))
            }

            Spacer(minLength: 6)

            if parsed.hasAnySelection {
                Button(lang.t("重置", "Reset")) {
                    editingBlockId = nil
                    peekOriginalBlockIds = []
                    model.resetAllConflictChoices()
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
            }

            Button {
                Task { await model.saveAndStageResolvedConflict() }
            } label: {
                Label(lang.t("保存并标记已解决", "Save & Mark Resolved"), systemImage: "checkmark")
            }
            .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 3, size: .regular))
            .disabled(!parsed.allResolved || editingBlockId != nil || model.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
