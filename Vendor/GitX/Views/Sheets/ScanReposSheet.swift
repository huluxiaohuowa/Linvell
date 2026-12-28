import AppKit
import SwiftUI

struct ScanReposSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var rootPath = (NSHomeDirectory() as NSString).appendingPathComponent("Code")
    @State private var discovered: [String] = []
    @State private var selectedPaths: Set<String> = []
    @State private var isScanning = false
    @State private var hasScanned = false

    private var existingPaths: Set<String> {
        Set(store.repositories.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
    }

    var body: some View {
        GlassSheetContainer(accentIndex: 3) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "doc.text.magnifyingglass", accentIndex: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("扫描文件夹批量导入", "Scan Folder to Import"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("递归查找目录下的 Git 仓库（最多 3 层深度）", "Recursively search for Git repositories (up to 3 levels deep)"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    TextField(lang.t("目录路径", "Folder path"), text: $rootPath)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .glassInputField(minHeight: 34)

                    if store.sshRoute == nil {
                        Button {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                rootPath = url.path
                                scan()
                            }
                        } label: {
                            Label(lang.t("选择...", "Choose..."), systemImage: "folder")
                        }
                        .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    }

                    Button {
                        scan()
                    } label: {
                        HStack(spacing: 6) {
                            if isScanning {
                                ProgressView()
                                    .controlSize(.mini)
                                    .colorInvert()
                                    .brightness(1)
                            } else {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(isScanning ? lang.t("扫描中...", "Scanning...") : lang.t("开始扫描", "Scan"))
                        }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 3, size: .regular))
                    .disabled(isScanning)
                }

                if discovered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScanned ? "folder.badge.questionmark" : "magnifyingglass.circle")
                            .font(.system(size: 30))
                            .foregroundStyle(.tertiary)
                        Text(hasScanned ? lang.t("未发现新的 Git 仓库", "No Git repositories found") : lang.t("点击“开始扫描”查找本地项目", "Click \"Scan\" to search for local repositories"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassCard(cornerRadius: 16, padding: 20)
                } else {
                    let existing = existingPaths
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(discovered, id: \.self) { path in
                                let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
                                let isExisting = existing.contains(standardized)
                                let isSelected = selectedPaths.contains(path)
                                let repoName = (path as NSString).lastPathComponent

                                ImportRepoSelectRow(
                                    name: repoName,
                                    path: path,
                                    groupName: nil,
                                    isExisting: isExisting,
                                    isMissing: false,
                                    isSelected: isSelected,
                                    existingLabel: lang.t("已添加", "Added"),
                                    missingLabel: lang.t("路径失效", "Missing")
                                ) {
                                    guard !isExisting else { return }
                                    if isSelected {
                                        selectedPaths.remove(path)
                                    } else {
                                        selectedPaths.insert(path)
                                    }
                                }
                            }
                        }
                    }
                    .glassCard(cornerRadius: 16, padding: 8)
                }
            }
        } footer: {
            HStack(spacing: 10) {
                if !discovered.isEmpty {
                    Button {
                        let existing = existingPaths
                        selectedPaths = Set(discovered.filter {
                            !existing.contains(URL(fileURLWithPath: $0).standardizedFileURL.path)
                        })
                    } label: {
                        Label(lang.t("全选未添加", "Select All New"), systemImage: "checkmark.circle")
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("导入所选 (\(selectedPaths.count))", "Import Selected (\(selectedPaths.count))")) {
                    Task {
                        let items = selectedPaths.sorted().map { path in
                            SourcetreeImportItem(
                                name: (path as NSString).lastPathComponent,
                                path: path,
                                groupName: nil,
                                existsOnDisk: true
                            )
                        }
                        await store.importRepositories(items)
                        dismiss()
                    }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 3, size: .regular))
                .disabled(selectedPaths.isEmpty)
            }
        }
        .frame(width: 600, height: 520)
        .onAppear { if store.sshRoute != nil { rootPath = store.remoteParent } }
    }

    private func scan() {
        isScanning = true
        hasScanned = true
        let target = rootPath,route = store.sshRoute
        Task.detached {
            let found:[String]
            if let route {
                do { found = try route.remote.request("git-scan",path:target).reports?.compactMap { $0.first.map(route.wrap) } ?? [] }
                catch {
                    await MainActor.run { store.showToast(error.localizedDescription,isError:true); isScanning = false }
                    return
                }
            } else { found = GitService.scanForRepositories(in:target,maxDepth:3) }
            await MainActor.run {
                discovered = found
                let existing = Set(store.repositories.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
                selectedPaths = Set(found.filter { !existing.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) })
                isScanning = false
            }
        }
    }
}

struct ImportRepoSelectRow: View {
    let name: String
    let path: String
    let groupName: String?
    let isExisting: Bool
    let isMissing: Bool
    let isSelected: Bool
    let existingLabel: String
    let missingLabel: String
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        let accentIndex = SavedRepository.stableAccentIndex(for: name)
        let accent = GitXTheme.accentColor(for: accentIndex)

        Button(action: onToggle) {
            HStack(spacing: 11) {
                Image(systemName: isExisting ? "checkmark.square.fill" : (isSelected ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 15))
                    .foregroundStyle(isExisting ? Color.secondary.opacity(0.45) : (isSelected ? accent : Color.secondary))

                RepoAvatarBadge(name: name, accentIndex: accentIndex, size: 28, cornerRadius: 7.5, showShadow: false)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(isExisting ? .secondary : .primary)
                            .lineLimit(1)
                        if let groupName {
                            StatusBadgePill(text: groupName, icon: "folder", tint: Color(hex: 0x4A8EF7))
                        }
                        if isMissing {
                            StatusBadgePill(text: missingLabel, tint: Color(hex: 0xF59E0B), filled: true)
                        }
                        if isExisting {
                            StatusBadgePill(text: existingLabel, tint: .secondary)
                        }
                    }
                    Text(SSHGitRoute.display(path))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected && !isExisting
                            ? accent.opacity(scheme == .dark ? 0.14 : 0.08)
                            : (isHovered && !isExisting ? GitXTheme.subtleFill(scheme: scheme) : Color.clear)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isExisting)
        .onHover { isHovered = $0 }
    }
}
