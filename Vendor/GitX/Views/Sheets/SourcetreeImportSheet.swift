import SwiftUI

struct SourcetreeImportSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var items: [SourcetreeImportItem] = []
    @State private var selectedPaths: Set<String> = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var includeMissing = false

    private var existingPaths: Set<String> {
        Set(store.repositories.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
    }

    var body: some View {
        GlassSheetContainer(accentIndex: 5) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "square.and.arrow.down.on.square.fill", accentIndex: 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("从 Sourcetree 一键导入", "Import from Sourcetree"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("自动读取 Sourcetree 的仓库与文件夹分组配置，保留原目录结构", "Automatically imports repositories and folder groups from Sourcetree"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            if let errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Color(hex: 0xEF4444))
                    Text(errorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(hex: 0xEF4444))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(cornerRadius: 16, padding: 20)
            } else if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(lang.t("正在解析 Sourcetree 配置...", "Reading Sourcetree bookmarks..."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(cornerRadius: 16, padding: 20)
            } else if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("未在 Sourcetree 配置中检测到仓库", "No repositories found in Sourcetree"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(cornerRadius: 16, padding: 20)
            } else {
                let existing = existingPaths
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        GlassFilterTogglePill(
                            title: lang.t("显示并允许勾选已失效路径", "Show missing paths"),
                            icon: "exclamationmark.triangle",
                            isOn: $includeMissing,
                            tint: Color(hex: 0xF59E0B)
                        )
                        Spacer()
                        StatusBadgePill(
                            text: lang.t("共发现 \(items.count) 个仓库", "Found \(items.count) repositories"),
                            tint: Color(hex: 0x8A63F2)
                        )
                    }

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(displayedItems) { item in
                                let standardized = URL(fileURLWithPath: item.path).standardizedFileURL.path
                                let isExisting = existing.contains(standardized)
                                let isSelected = selectedPaths.contains(item.path)

                                ImportRepoSelectRow(
                                    name: item.name,
                                    path: item.path,
                                    groupName: item.groupName,
                                    isExisting: isExisting,
                                    isMissing: !item.existsOnDisk,
                                    isSelected: isSelected,
                                    existingLabel: lang.t("已导入", "Imported"),
                                    missingLabel: lang.t("路径失效", "Missing")
                                ) {
                                    guard !isExisting else { return }
                                    if isSelected {
                                        selectedPaths.remove(item.path)
                                    } else {
                                        selectedPaths.insert(item.path)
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
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(lang.t("导入所选 (\(selectedPaths.count))", "Import Selected (\(selectedPaths.count))")) {
                    Task {
                        let chosen = items.filter { selectedPaths.contains($0.path) }
                        await store.importRepositories(chosen)
                        dismiss()
                    }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 5, size: .regular))
                .disabled(selectedPaths.isEmpty)
            }
        }
        .frame(width: 620, height: 540)
        .task {
            isLoading = true
            defer { isLoading = false }
            do {
                let loaded = try SourcetreeImporter.loadItems()
                items = loaded
                let existing = Set(store.repositories.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
                selectedPaths = Set(loaded.filter { $0.existsOnDisk && !existing.contains(URL(fileURLWithPath: $0.path).standardizedFileURL.path) }.map(\.path))
            } catch {
                errorMessage = lang.t("读取 Sourcetree 配置失败：\(error.localizedDescription)", "Failed to read Sourcetree configuration: \(error.localizedDescription)")
            }
        }
    }

    private var displayedItems: [SourcetreeImportItem] {
        includeMissing ? items : items.filter(\.existsOnDisk)
    }
}
