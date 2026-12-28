import SwiftUI

struct BranchPushSheet: View {
    @Bindable var model: RepositoryWorkspaceModel
    let choice: BranchPush
    @Environment(\.appLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var target: BranchPush.Target?
    @State private var submitting = false
    @State private var failure: String?

    var body: some View {
        GlassSheetContainer(accentIndex: model.repository.accentIndex) {
            HStack(spacing: 12) {
                GlassSheetBadgeIcon(symbol: "arrow.up.circle", accentIndex: model.repository.accentIndex)
                VStack(alignment: .leading, spacing: 4) {
                    Text(lang.t("选择推送目标", "Choose Push Destination")).font(.headline)
                    Text("\(choice.local) · \(choice.tip.prefix(8))").font(.system(.callout, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle).help(choice.local)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                Text(lang.t("本地分支与上游名称不同。本次选择不会更改跟踪关系。", "Local and upstream names differ. This push will not change tracking."))
                option(.upstream, title: lang.t("推送到上游", "Push to upstream"), path: choice.upstreamLabel)
                option(.sameName, title: lang.t("新建同名远程分支（仅新建）", "Create same-name remote branch (new only)"), path: choice.sameNameLabel)
                if choice.tags { Text(lang.t("同时推送全部标签", "All tags will also be pushed")).foregroundStyle(.orange) }
                if choice.forceWithLease && target == .upstream {
                    Text(lang.t("将对上游执行带租约的强制推送。", "Will force push to the upstream with lease.")).foregroundStyle(.orange)
                }
                if let failure { Text(failure).foregroundStyle(.red).lineLimit(4).help(failure) }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            HStack {
                if submitting { ProgressView().controlSize(.small) }
                Spacer()
                Button(lang.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .regular)).keyboardShortcut(.cancelAction)
                Button(lang.t("推送", "Push")) {
                    guard let target, !submitting else { return }
                    submitting = true
                    Task {
                        failure = await model.push(choice: choice, target: target)
                        submitting = false
                        if failure == nil { dismiss() }
                    }
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: model.repository.accentIndex, size: .regular))
                .disabled(target == nil || model.isBusy)
            }
        }
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
        .frame(width: 460)
    }

    private func option(_ value: BranchPush.Target, title: String, path: String) -> some View {
        Button {
            target = value
            failure = nil
        } label: {
            HStack(spacing: 10) {
                Image(systemName: target == value ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(GitXTheme.accentColor(for: model.repository.accentIndex))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(path).font(.system(.callout, design: .monospaced)).textSelection(.disabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(12)
            .background(GitXTheme.subtleFill(scheme: colorScheme), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @Environment(\.colorScheme) private var colorScheme
}
