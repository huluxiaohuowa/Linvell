import AppKit
import SwiftUI

struct CloneRepoSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    @State private var urlText = ""
    @State private var destinationParent = (NSHomeDirectory() as NSString).appendingPathComponent("Code")
    @State private var folderName = ""
    @State private var isCloning = false
    @State private var errorMessage: String?

    var body: some View {
        GlassSheetContainer(accentIndex: 1) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "arrow.down.circle.fill", accentIndex: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("从 URL 克隆仓库", "Clone Repository from URL"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    Text(lang.t("支持 HTTPS 或 SSH 地址，克隆完成后自动加入列表", "Supports HTTPS or SSH URLs; automatically added after cloning"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    GlassFieldRow(label: lang.t("仓库地址 (URL)", "Repository URL")) {
                        TextField("https://github.com/user/repo.git", text: $urlText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .glassInputField(minHeight: 36)
                    }

                    GlassHairlineDivider()

                    GlassFieldRow(label: lang.t("目标父目录", "Destination Folder")) {
                        HStack(spacing: 8) {
                            TextField(destinationParent, text: $destinationParent)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .glassInputField(minHeight: 36)

                            if store.sshRoute == nil {
                                Button {
                                    let panel = NSOpenPanel()
                                    panel.canChooseDirectories = true
                                    panel.canChooseFiles = false
                                    panel.canCreateDirectories = true
                                    if panel.runModal() == .OK, let url = panel.url {
                                        destinationParent = url.path
                                    }
                                } label: {
                                    Label(lang.t("选择...", "Choose..."), systemImage: "folder")
                                }
                                .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                            }
                        }
                    }

                    GlassHairlineDivider()

                    GlassFieldRow(label: lang.t("文件夹名（可选）", "Folder Name (optional)")) {
                        TextField(lang.t("默认自动从 URL 提取", "Auto-derived from URL"), text: $folderName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .glassInputField(minHeight: 36)
                    }
                }
                .glassCard(cornerRadius: 16, padding: 16)

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: 0xEF4444))
                        Text(errorMessage)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color(hex: 0xEF4444))
                            .lineLimit(3)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(hex: 0xEF4444).opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(hex: 0xEF4444).opacity(0.28), lineWidth: 1)
                    }
                }
            }
        } footer: {
            HStack(spacing: 10) {
                if isCloning {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)
                        Text(lang.t("正在克隆远程仓库...", "Cloning remote repository..."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button {
                    Task { await startClone() }
                } label: {
                    HStack(spacing: 6) {
                        if isCloning {
                            ProgressView()
                                .controlSize(.mini)
                                .colorInvert()
                                .brightness(1)
                        }
                        Text(isCloning ? lang.t("正在克隆...", "Cloning...") : lang.t("开始克隆", "Clone"))
                    }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 1, size: .regular))
                .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCloning)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 540)
        .onAppear { if store.sshRoute != nil { destinationParent = store.remoteParent } }
    }

    private func startClone() async {
        isCloning = true
        errorMessage = nil
        defer { isCloning = false }
        do {
            let clonedPath = try await GitService.cloneRepository(
                url: urlText,
                destinationParent: store.sshRoute?.wrap(destinationParent) ?? destinationParent,
                folderName: folderName.isEmpty ? nil : folderName
            )
            await store.addRepository(path: clonedPath, selectAfter: true)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
