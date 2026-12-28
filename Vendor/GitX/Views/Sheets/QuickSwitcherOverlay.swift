import SwiftUI

struct QuickSwitcherOverlay: View {
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var matches: [SavedRepository] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.repositories }
        return store.repositories.filter { $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(scheme == .dark ? 0.5 : 0.25)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField(lang.t("快速跳转到仓库...", "Jump to repository..."), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15.5))
                        .focused($searchFocused)
                        .onSubmit {
                            if let first = matches.first {
                                session.selectedDestination = .repository(first.id)
                                close()
                            }
                        }
                    Button {
                        close()
                    } label: {
                        Text("ESC")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .glassFieldSurface(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)

                GlassHairlineDivider()

                ScrollView {
                    LazyVStack(spacing: 4) {
                        QuickSwitcherHoverRow {
                            session.selectedDestination = .dashboard
                            close()
                        } content: {
                            switcherActionRow(title: lang.t("全局总览", "Overview"), subtitle: lang.t("所有仓库状态与批量操作", "All repository statuses and batch actions"), icon: "square.grid.2x2.fill", tint: Color(hex: 0x4A8EF7))
                        }

                        QuickSwitcherHoverRow {
                            session.selectedDestination = .globalStats
                            close()
                        } content: {
                            switcherActionRow(title: lang.t("数据统计", "Statistics"), subtitle: lang.t("跨仓库年度热力图与趋势", "Cross-repo yearly heatmap and trends"), icon: "chart.bar.xaxis", tint: Color(hex: 0x39B87A))
                        }

                        let results = matches
                        if !results.isEmpty {
                            GlassHairlineDivider()
                                .padding(.vertical, 5)
                                .padding(.horizontal, 8)
                            ForEach(results) { repo in
                                let summary = store.statusSummaries[repo.id]
                                QuickSwitcherHoverRow {
                                    session.selectedDestination = .repository(repo.id)
                                    close()
                                } content: {
                                    HStack(spacing: 11) {
                                        RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 28, cornerRadius: 7.5, imagePath: store.iconPath(for: repo))
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            HStack(spacing: 6) {
                                                Text(repo.name)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(.primary)
                                                if repo.isLinkedWorktree {
                                                    StatusBadgePill(text: "Worktree", icon: "rectangle.stack", tint: Color(hex: 0x0EA5E9))
                                                }
                                            }
                                            Text(repo.abbreviatedPath)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if let summary, !summary.isMissing {
                                            StatusBadgePill(text: summary.currentBranch, tint: GitXTheme.accentColor(for: repo.accentIndex))
                                            if summary.totalDirtyCount > 0 {
                                                StatusBadgePill(text: "\(summary.totalDirtyCount)", tint: Color(hex: 0xF06A4E), filled: true)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                }
                            }
                        } else {
                            Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? lang.t("暂无仓库", "No repositories yet")
                                 : lang.t("没有匹配的仓库", "No matching repositories"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 420)
            }
            .frame(width: 580)
            .glassFloatingSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.24), radius: 30, x: 0, y: 14)
            .padding(.top, 84)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            searchFocused = true
        }
        .onExitCommand {
            close()
        }
    }

    private func switcherActionRow(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.15))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.16)) {
            session.showQuickSwitcher = false
        }
    }
}

private struct QuickSwitcherHoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content
                .background { GlassMenuHighlight(hovered: isHovered) }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
