import SwiftUI

struct ChangeListSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    var editingList: ChangeList? = nil
    var initialPaths: [String] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var name: String = ""
    @State private var comment: String = ""
    @State private var accentIndex: Int = 1
    @State private var setActive: Bool = false
    @State private var excludeFromCommit: Bool = false

    private var isEditing: Bool { editingList != nil }
    private var isDefaultList: Bool { editingList?.isDefault == true }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        if isDefaultList { return true }
        return !trimmedName.isEmpty
    }

    var body: some View {
        GlassSheetContainer(accentIndex: accentIndex) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(
                    symbol: excludeFromCommit ? "lock.doc.fill" : "list.bullet.rectangle.portrait.fill",
                    accentIndex: accentIndex
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(isEditing ? lang.t("编辑变更列表", "Edit Changelist") : lang.t("新建变更列表", "New Changelist"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(
                        isEditing
                            ? lang.t("调整列表名称、色标与防误提交保护", "Update list name, accent color, and commit protection")
                            : lang.t("按任务归类本地未提交改动，互不干扰", "Group uncommitted changes by task without interfering")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if !isEditing {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(lang.t("常用预设", "Quick Presets"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            presetPill(
                                title: lang.t("本地配置 (不提交)", "Local Config (Protected)"),
                                icon: "lock.fill",
                                accent: 2,
                                presetName: lang.t("本地配置", "Local Config")
                            )
                            presetPill(
                                title: lang.t("临时调试 (不提交)", "Temp Debug (Protected)"),
                                icon: "ladybug.fill",
                                accent: 0,
                                presetName: lang.t("临时调试", "Temp Debug")
                            )
                        }
                    }
                }

                if !initialPaths.isEmpty && !isEditing {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(GitXTheme.accentColor(for: accentIndex))
                        Text(
                            excludeFromCommit
                                ? lang.t("创建后将自动移入 \(initialPaths.count) 个文件并保护不提交", "\(initialPaths.count) file(s) will be moved and protected from commit")
                                : lang.t("创建后将自动移入 \(initialPaths.count) 个文件并仅选中此分组提交", "\(initialPaths.count) file(s) will be moved and selected exclusively for commit")
                        )
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        GitXTheme.accentColor(for: accentIndex).opacity(scheme == .dark ? 0.16 : 0.10),
                        in: Capsule(style: .continuous)
                    )
                }

                GlassFieldRow(label: lang.t("列表名称", "List Name")) {
                    TextField(
                        isDefaultList
                            ? lang.t("留空使用默认名称（默认变更）", "Leave blank for default name (Changes)")
                            : lang.t("例如：需求A-支付逻辑、本地配置", "e.g. Feature A, Do Not Commit"),
                        text: $name
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .glassInputField(minHeight: 36)
                    .onSubmit {
                        submit()
                    }
                }

                GlassFieldRow(label: lang.t("色标", "Accent Color")) {
                    HStack(spacing: 10) {
                        ForEach(Array(GitXTheme.accentPairs.enumerated()), id: \.offset) { idx, pair in
                            let selected = accentIndex == idx
                            Button {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                    accentIndex = idx
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(GitXTheme.accentGradient(for: idx))
                                        .frame(width: 24, height: 24)
                                        .shadow(
                                            color: pair.start.opacity(selected ? 0.45 : 0.20),
                                            radius: selected ? 6 : 2,
                                            x: 0,
                                            y: selected ? 2 : 1
                                        )
                                    if selected {
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: 2)
                                            .frame(width: 24, height: 24)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(pair.name)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }

                GlassFieldRow(label: lang.t("备注（可选）", "Comment (optional)")) {
                    TextField(lang.t("记录该变更列表的用途或默认提交说明", "Optional note or default commit message"), text: $comment)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .glassInputField(minHeight: 34)
                        .onSubmit {
                            submit()
                        }
                }

                GlassHairlineDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("设为当前激活列表", "Set as Active Changelist"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(lang.t("之后新修改的文件会自动归入此列表", "New local changes will automatically land here"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $setActive)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(GitXTheme.accentColor(for: accentIndex))
                        .disabled(editingList?.isActive == true)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("开启不提交保护 (Do Not Commit)", "Protect from Commit (Do Not Commit)"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(lang.t("禁止误提交，并记住路径以便再次修改时自动归类", "Exclude from commits and remember paths when modified again"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $excludeFromCommit)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Color(hex: 0xF29F3D))
                }
            }
            .glassCard(cornerRadius: 16, padding: 16)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(lang.t("取消", "Cancel")) {
                    model.moveAfterCreatePaths = []
                    dismiss()
                }
                .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                .keyboardShortcut(.cancelAction)

                Button(isEditing ? lang.t("保存修改", "Save Changes") : lang.t("创建列表", "Create List")) {
                    submit()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: accentIndex, size: .regular))
                .disabled(!canSubmit)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 470)
        .onAppear {
            if let editingList {
                name = editingList.name
                comment = editingList.comment
                accentIndex = editingList.accentIndex
                setActive = editingList.isActive
                excludeFromCommit = editingList.isExcludedFromCommit
            } else {
                let usedCount = model.changeListState.lists.count
                accentIndex = (usedCount + 1) % GitXTheme.accentPairs.count
            }
        }
    }

    private func presetPill(title: String, icon: String, accent: Int, presetName: String) -> some View {
        let color = GitXTheme.accentColor(for: accent)
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                name = presetName
                accentIndex = accent
                excludeFromCommit = true
                setActive = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(color.opacity(scheme == .dark ? 0.18 : 0.11), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(color.opacity(0.32), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        guard canSubmit else { return }
        if let editingList {
            model.updateChangeList(
                id: editingList.id,
                name: name,
                comment: comment,
                accentIndex: accentIndex,
                setActive: setActive,
                excludeFromCommit: excludeFromCommit
            )
        } else {
            let paths = initialPaths
            model.moveAfterCreatePaths = []
            model.createChangeList(
                name: name,
                comment: comment,
                accentIndex: accentIndex,
                setActive: setActive,
                excludeFromCommit: excludeFromCommit,
                initialPaths: paths
            )
        }
        dismiss()
    }
}
