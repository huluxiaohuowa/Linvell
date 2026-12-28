import SwiftUI

public enum GitEditorPanel {
    case submodules, operations, review, history

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .submodules: lang.t("子模块", "Submodules")
        case .operations: lang.t("Git 操作", "Git Operations")
        case .review: lang.t("分块审查", "Hunk Review")
        case .history: lang.t("历史检索", "History Search")
        }
    }
}

struct EditorPanelContent: NSViewRepresentable {
    let content: NSView
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo:container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo:container.trailingAnchor),
            content.topAnchor.constraint(equalTo:container.topAnchor),
            content.bottomAnchor.constraint(equalTo:container.bottomAnchor)
        ])
        return container
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

struct EditorPanelCommands: View {
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.appLanguage) private var lang

    private func item(_ zh:String,_ en:String,_ icon:String,_ action:String) -> some View {
        Button(lang.t(zh,en),systemImage:icon) { session.host?.invoke(action) }
    }

    var body: some View {
        HStack(spacing:6) {
            Menu {
                item("分块审查与暂存","Review & Stage Hunks","text.line.first.and.arrowtriangle.forward","reviewHunks")
                item("审查改动文件","Review Changed Files","doc.text.magnifyingglass","reviewGitChanges")
                item("审查仓库文件","Repository Review","folder","reviewRepositoryFiles")
                item("历史检索","History Search","clock","searchHistory")
                item("差异外观","Diff Appearance","paintpalette","diffSettings")
                item("比较分支与标签","Compare References","arrow.left.arrow.right","compareRefs")
            } label: {
                Label(lang.t("审查","Review"),systemImage:"text.magnifyingglass")
            }
            Menu {
                item("Git 操作控制台","Git Operations","terminal","operations")
                item("命令日志","Command Log","list.bullet.rectangle","showGitJournal")
                item("子模块","Submodules","shippingbox","submodules")
                Divider()
                item("管理工作树","Manage Worktrees","rectangle.stack","showGitWorktrees")
                item("完成工作树","Finish Worktree","checkmark.circle","finishGitWorktree")
                item("清理已合并工作树","Clean Up Merged Worktrees","trash","cleanWorktrees")
                Divider()
                item("分支与标签","Branches and Tags","tag","references")
                item("提交片段","Commit Snippets","text.badge.plus","snippets")
                item("插入提交模板","Insert Commit Template","doc.on.clipboard","template")
                item("仓库管理","Manage Repositories","folder","repositories")
                item("打开终端","Open Terminal","terminal","openGitTerminal")
                if store.sshRoute == nil { item("打开方式","Open in…","arrow.up.forward.app","external") }
                else {
                    Button(lang.t("打开远程目录","Open Remote Folder"),systemImage:"folder") {
                        if let path = session.host?.selectedPath { session.host?.onRemoteDirectory?(path,false) }
                    }
                }
                item("Git 偏好设置","Git Preferences","gearshape","reviewSettings")
                item("Git 工具","Git Tools","ellipsis.circle","showGitTools")
            } label: {
                Label(lang.t("操作","Actions"),systemImage:"terminal")
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.system(size:12,weight:.medium))
        .foregroundStyle(GitXTheme.editor.foreground)
        .disabled(session.editorBusy)
    }
}
