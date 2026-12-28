import SwiftUI

/// Shared by the remote-branch shortcut and the new branch form.
struct ExistingTrackingBranches: View {
    @Bindable var model: RepositoryWorkspaceModel
    let remote: GitBranch
    @Binding var name: String
    @Binding var submitting: Bool
    @Binding var failure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    private var candidates: [GitBranch] {
        let proposed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.localBranches.filter { $0.upstreamRef == remote.fullRef || $0.localName == proposed }
    }

    var body: some View {
        let locals = candidates
        if !locals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(lang.t("已有本地分支", "Existing local branches")).font(.caption.bold())
                    Spacer()
                    Button(lang.t("使用其他名称", "Use another name")) { name = "" }
                        .buttonStyle(.link)
                }
                if locals.contains(where: { $0.upstreamRef != nil && $0.upstreamRef != remote.fullRef }) {
                    Text(lang.t("同名分支已跟踪其他上游，切换会保留原跟踪关系。",
                                "The same-name branch tracks another upstream. Switching keeps that upstream."))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(locals) { local in
                            row(local)
                        }
                    }
                }
                .frame(height: CGFloat(min(locals.count, 3)) * 44)
            }
            .disabled(submitting || model.isBusy)
        }
    }

    private func row(_ local: GitBranch) -> some View {
        let occupied = !local.isCurrent && model.worktreeByBranch[local.localName] != nil
        let mismatch = local.upstreamRef != nil && local.upstreamRef != remote.fullRef
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(local.localName).font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text(local.upstream
                     ?? lang.t("尚未设置上游", "No upstream"))
                    .font(.caption)
                    .foregroundStyle(mismatch ? Color.orange : Color.secondary)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .help(local.upstreamRef ?? local.localName)
            Spacer()
            if local.upstreamRef == nil {
                Button(lang.t("设置跟踪", "Set upstream")) {
                    run {
                        await model.performBranchAction(lang.t("设置跟踪", "Set upstream")) {
                            try await GitService.setMissingUpstream(at: model.repository.path, local: local, remote: remote)
                        }
                    }
                }
                .help(lang.t("仅设置上游，不切换或移动分支", "Only set upstream without switching or moving the branch"))
            }
            if local.isCurrent {
                Text(lang.t("当前", "Current")).font(.caption).foregroundStyle(.secondary)
            } else {
                Button(occupied ? lang.t("前往工作树", "Open worktree") : lang.t("切换", "Switch")) {
                    run { await model.activateLocal(local) }
                }
            }
        }
        .frame(height: 38)
        .controlSize(.small)
    }

    private func run(_ action: @escaping @MainActor () async -> String?) {
        guard !submitting, !model.isBusy else { return }
        submitting = true
        Task {
            failure = await action()
            submitting = false
            if failure == nil { dismiss() }
        }
    }
}
