import SwiftUI

struct NewGroupSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var name = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        GlassSheetContainer(accentIndex: 6) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "folder.badge.plus", accentIndex: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("新建仓库分组", "New Repository Group"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("通过文件夹分组归类整理本地项目", "Organize local repositories into folder groups"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                GlassFieldRow(label: lang.t("分组名称", "Group Name")) {
                    TextField(lang.t("例如：工作项目、个人工具", "e.g. Work, Personal"), text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .glassInputField(minHeight: 36)
                        .onSubmit {
                            createIfValid()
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
                Button(lang.t("创建分组", "Create Group")) {
                    createIfValid()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 6, size: .regular))
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420)
    }

    private func createIfValid() {
        guard !trimmedName.isEmpty else { return }
        store.ensureGroup(named: trimmedName)
        dismiss()
    }
}

struct SaveStashSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var message = ""
    @State private var includeUntracked = true

    var body: some View {
        GlassSheetContainer(accentIndex: 5) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "archivebox.fill", accentIndex: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("保存贮藏 (Stash)", "Save Stash"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("暂存当前工作区改动，随时可恢复", "Shelve current working tree changes for later"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                GlassFieldRow(label: lang.t("贮藏说明（可选）", "Stash Message (optional)")) {
                    TextField(lang.t("例如：临时保存登录页样式", "e.g. WIP login page styles"), text: $message)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .glassInputField(minHeight: 36)
                        .onSubmit {
                            submit()
                        }
                }

                GlassHairlineDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("包含未跟踪的文件 (-u)", "Include Untracked Files (-u)"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(lang.t("一并保存尚未 git add 的新建文件", "Also stash newly created untracked files"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $includeUntracked)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(GitXTheme.accentColor(for: 5))
                }
            }
            .glassCard(cornerRadius: 16, padding: 16)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("保存贮藏", "Save Stash")) {
                    submit()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 5, size: .regular))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 440)
    }

    private func submit() {
        Task {
            await model.saveStash(message: message, includeUntracked: includeUntracked)
            dismiss()
        }
    }
}

struct CreateTagSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var tagName = ""
    @State private var message = ""

    private var trimmedTagName: String {
        tagName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        GlassSheetContainer(accentIndex: 2) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "tag.fill", accentIndex: 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(lang.t("新建标签 (Tag)", "New Tag"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    if let target = model.tagTargetHash {
                        StatusBadgePill(
                            text: lang.t("目标提交：\(target.prefix(8))", "Target commit: \(target.prefix(8))"),
                            icon: "number",
                            tint: GitXTheme.accentColor(for: 2)
                        )
                    } else {
                        Text(lang.t("为当前版本创建发布标签", "Create a release tag at the current HEAD"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                GlassFieldRow(label: lang.t("标签名称", "Tag Name")) {
                    TextField(lang.t("例如：v1.0.0", "e.g. v1.0.0"), text: $tagName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .glassInputField(minHeight: 36)
                        .onSubmit {
                            submit()
                        }
                }

                GlassFieldRow(label: lang.t("附注信息（可选）", "Annotation (optional)")) {
                    TextField(lang.t("留空则创建轻量标签", "Leave empty for a lightweight tag"), text: $message)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .glassInputField(minHeight: 36)
                }
            }
            .glassCard(cornerRadius: 16, padding: 16)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("创建标签", "Create Tag")) {
                    submit()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 2, size: .regular))
                .disabled(trimmedTagName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 440)
    }

    private func submit() {
        let name = trimmedTagName
        guard !name.isEmpty else { return }
        Task {
            await model.createTag(name: name, target: model.tagTargetHash, message: message)
            dismiss()
        }
    }
}

struct RepoSettingsSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private enum SectionTab: String, CaseIterable, Identifiable {
        case identity
        case gitignore

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .identity: return "person.crop.circle.fill"
            case .gitignore: return "eye.slash.fill"
            }
        }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .identity: return lang.t("身份与远端", "Identity & Remote")
            case .gitignore: return ".gitignore"
            }
        }
    }

    @State private var userName = ""
    @State private var userEmail = ""
    @State private var remoteURL = ""
    @State private var ignoreDigest:String?
    @State private var gitignoreText = ""
    @State private var selectedSection: SectionTab = .identity

    private var gitignoreURL: URL {
        URL(fileURLWithPath: model.repository.path).appendingPathComponent(".gitignore")
    }

    private var gitignoreLineCount: Int {
        guard !gitignoreText.isEmpty else { return 0 }
        return gitignoreText.components(separatedBy: .newlines).count
    }

    var body: some View {
        let liveRepo = store.repositories.first(where: { $0.id == model.repository.id }) ?? model.repository
        let accent = GitXTheme.accentColor(for: liveRepo.accentIndex)

        GlassSheetContainer(accentIndex: liveRepo.accentIndex) {
            HStack(spacing: 13) {
                RepoAvatarBadge(
                    name: liveRepo.name,
                    accentIndex: liveRepo.accentIndex,
                    size: 44,
                    cornerRadius: 12,
                    imagePath: store.iconPath(for: liveRepo)
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(lang.t("\(liveRepo.name) 仓库设置", "\(liveRepo.name) Settings"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(liveRepo.abbreviatedPath)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                HStack(spacing: 7) {
                    Button {
                        store.chooseRepositoryIconPanel(for: liveRepo.id)
                    } label: {
                        Label(lang.t("选择图标", "Choose Icon"), systemImage: "photo")
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: accent, size: .compact))

                    if liveRepo.iconFileName != nil {
                        Button {
                            store.resetRepositoryIcon(for: liveRepo.id)
                        } label: {
                            Label(lang.t("恢复默认", "Reset"), systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                GlassPillSegmentedControl(
                    options: SectionTab.allCases,
                    selection: $selectedSection,
                    label: { $0.title(in: lang) },
                    icon: { $0.icon },
                    fullWidth: true
                )

                if selectedSection == .identity {
                    VStack(alignment: .leading, spacing: 14) {
                        GlassFieldRow(label: lang.t("局部用户名 (user.name)", "Local user.name"), labelWidth: 168) {
                            TextField(lang.t("留空则继承全局配置", "Leave empty to inherit global"), text: $userName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .glassInputField(minHeight: 36)
                        }

                        GlassHairlineDivider()

                        GlassFieldRow(label: lang.t("局部邮箱 (user.email)", "Local user.email"), labelWidth: 168) {
                            TextField(lang.t("留空则继承全局配置", "Leave empty to inherit global"), text: $userEmail)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .glassInputField(minHeight: 36)
                        }

                        if model.remotes.contains(where: { $0.name == "origin" }) {
                            GlassHairlineDivider()

                            GlassFieldRow(label: lang.t("Origin 远端地址", "Origin Remote URL"), labelWidth: 168) {
                                TextField("https://github.com/user/repo.git", text: $remoteURL)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .glassInputField(minHeight: 36)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Text(lang.t("留空并保存后，将自动继承全局 Git 身份配置。", "Leaving fields empty inherits your global Git identity config."))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                    .glassCard(cornerRadius: 16, padding: 16)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(".gitignore", systemImage: "doc.plaintext")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            StatusBadgePill(
                                text: lang.t("\(gitignoreLineCount) 行", "\(gitignoreLineCount) lines"),
                                tint: accent
                            )
                        }

                        TextEditor(text: $gitignoreText)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(10)
                            .glassFieldSurface()
                    }
                    .glassCard(cornerRadius: 16, padding: 14)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: selectedSection)
        } footer: {
            HStack(spacing: 10) {
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("保存", "Save")) {
                    Task { await save() }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: liveRepo.accentIndex, size: .regular))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 560, height: 480)
        .task {
            await model.loadBranchesAndMeta()
            userName = await GitService.readLocalConfig(at: model.repository.path, key: "user.name")
            userEmail = await GitService.readLocalConfig(at: model.repository.path, key: "user.email")
            remoteURL = model.remotes.first(where: { $0.name == "origin" })?.fetchURL ?? ""
            if let route = store.sshRoute {
                let path = SSHGitRoute.path(gitignoreURL.path),root = SSHGitRoute.path(model.repository.path)
                if let reply = await Task.detached(operation:{
                    try? route.remote.request("review-read",path:path,digest:"large",repositoryRoot:root)
                }).value,let encoded = reply.content,let data = Data(base64Encoded:encoded) {
                    gitignoreText = String(decoding:data,as:UTF8.self)
                    ignoreDigest = reply.digest
                }
            } else if let content = try? String(contentsOf: gitignoreURL, encoding: .utf8) {
                gitignoreText = content
            }
        }
    }

    private func save() async {
        do {
            if selectedSection == .identity {
                try await GitService.writeLocalConfig(at: model.repository.path, key: "user.name", value: userName)
                try await GitService.writeLocalConfig(at: model.repository.path, key: "user.email", value: userEmail)
                if !remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   model.remotes.contains(where: { $0.name == "origin" }) {
                    try await GitService.setRemoteURL(at: model.repository.path, name: "origin", url: remoteURL)
                }
                await model.loadBranchesAndMeta(force: true)
            } else {
                if let route = store.sshRoute {
                    try await route.save(Data(gitignoreText.utf8),at:gitignoreURL,root:model.repository.path,expected:ignoreDigest ?? "missing")
                } else {
                    try gitignoreText.write(to:gitignoreURL,atomically:true,encoding:.utf8)
                }
                await model.refreshStatusAndChanges()
            }
            store.showToast(lang.t("已保存仓库设置", "Saved repository settings"))
            dismiss()
        } catch {
            store.showToast(lang.t("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)"), isError: true)
        }
    }
}
