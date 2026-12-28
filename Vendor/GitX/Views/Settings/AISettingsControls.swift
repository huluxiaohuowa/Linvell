import SwiftUI

private let aiAccent = GitXTheme.accentColor(for: 5)

struct AIProfileRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.appLanguage) private var lang
    @State private var choosing = false
    @State private var naming = false
    @State private var name = ""
    @State private var confirmation: GlassConfirmDialogData?

    private var current: AIProfile? { store.settings.currentAIProfile }
    private var config: AIConfig { store.settings.aiConfig }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var replacing: Bool { store.settings.aiProfiles.contains { $0.name == trimmedName } }

    var body: some View {
        HStack(spacing: 8) {
            AIFieldLabel(title: lang.t("常用配置", "Profiles"))
            AIChoiceButton(icon: "square.stack.3d.up", value: current?.name,
                           placeholder: store.settings.aiProfiles.isEmpty
                                ? lang.t("尚未保存配置", "No saved profiles")
                                : lang.t("选择已保存的配置", "Choose a saved profile"),
                           presented: $choosing)
                .disabled(store.settings.aiProfiles.isEmpty)
                .popover(isPresented: $choosing, arrowEdge: .bottom) { profileList.glassPopoverSurface() }
            if current == nil {
                Button {
                    name = store.settings.suggestedAIProfileName
                    naming = true
                } label: {
                    Label(lang.t("保存配置", "Save Profile"), systemImage: "bookmark")
                }
                .buttonStyle(GlassSecondaryButtonStyle(tint: aiAccent, size: .compact))
                .disabled(config.validEndpoint == nil || config.model.isEmpty)
                .popover(isPresented: $naming, arrowEdge: .bottom) { nameEditor.glassPopoverSurface() }
            } else {
                Button {
                    store.settings.startNewAIProfile()
                    store.saveSettings()
                } label: {
                    Label(lang.t("新增配置", "New Profile"), systemImage: "plus")
                }
                .buttonStyle(GlassSecondaryButtonStyle(tint: aiAccent, size: .compact))
            }
        }
        .sheet(item: $confirmation) { GlassConfirmSheet(data: $0) }
    }

    private var profileList: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(store.settings.aiProfiles) { profile in
                    HStack(spacing: 4) {
                        AIChoiceRow(title: profile.name, detail: profile.model, selected: current?.id == profile.id) {
                            choosing = false
                            store.settings.selectAIProfile(profile)
                            store.saveSettings()
                        }
                        GlassCircleIconButton(symbol: "trash", size: 24, iconSize: 10, isDestructive: true,
                                              help: lang.t("删除配置", "Delete profile")) {
                            choosing = false
                            confirmDeletion(profile)
                        }
                    }
                }
            }
        }
        .frame(width: 316, height: min(CGFloat(store.settings.aiProfiles.count) * 49, 245))
        .padding(9)
    }

    private var nameEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lang.t("保存 AI 配置", "Save AI Profile"))
                .font(.system(size: 13, weight: .semibold))
            TextField(lang.t("配置名称", "Profile name"), text: $name)
                .textFieldStyle(.plain)
                .modifier(GlassMenuSearchField(focused: false))
            Text(replacing
                 ? lang.t("已有同名配置，更新后将替换原配置。", "Updating will replace the existing profile with this name.")
                 : lang.t("保存服务地址、API Key 和当前模型。", "Save the endpoint, API key and selected model."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(lang.t("取消", "Cancel")) { naming = false }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                    .keyboardShortcut(.cancelAction)
                Button(replacing ? lang.t("更新配置", "Update Profile") : lang.t("保存", "Save")) {
                    naming = false
                    store.settings.saveAIProfile(named: trimmedName)
                    store.saveSettings()
                }
                .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 5, size: .compact))
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 265)
        .padding(15)
    }

    private func confirmDeletion(_ profile: AIProfile) {
        let active = current?.id == profile.id
        confirmation = GlassConfirmDialogData(
            title: lang.t("删除 AI 配置？", "Delete AI profile?"), subtitle: profile.name,
            message: active
                ? lang.t("此配置正在使用。删除后会清空当前连接信息。", "This profile is in use. Deleting it will also clear the current connection.")
                : lang.t("删除后无法恢复此配置。", "This profile cannot be recovered once deleted."),
            confirmTitle: lang.t("删除", "Delete"), symbol: "trash", accentIndex: 5
        ) {
            store.settings.deleteAIProfile(profile)
            store.saveSettings()
        }
    }
}

struct AIModelRow: View {
    @Environment(\.appLanguage) private var lang
    @Binding var selection: String
    let list: AIModelList
    let refresh: () -> Void
    @State private var choosing = false

    var body: some View {
        HStack(spacing: 8) {
            AIFieldLabel(title: lang.t("模型", "Model"))
            AIChoiceButton(icon: "cpu", value: selection.isEmpty ? nil : selection,
                           placeholder: list.loading ? lang.t("正在加载模型…", "Loading models…")
                              : lang.t("选择或输入模型 ID", "Select or enter a model ID"),
                           presented: $choosing)
                .popover(isPresented: $choosing, arrowEdge: .bottom) {
                    AIModelPicker(models: list.models, loading: list.loading, selection: selection) { model in
                        selection = model
                        choosing = false
                    }
                }
            if list.loading {
                ProgressView().controlSize(.small).frame(width: 28, height: 28)
            } else {
                GlassCircleIconButton(symbol: "arrow.clockwise", tint: aiAccent, useCardSurface: true,
                                      help: lang.t("刷新模型", "Refresh models"), action: refresh)
                    .accessibilityLabel(lang.t("刷新模型", "Refresh models"))
            }
        }
    }
}

struct AIModelPicker: View {
    let models: [String]
    let loading: Bool
    let selection: String
    let select: (String) -> Void

    @Environment(\.appLanguage) private var lang
    @State private var search = ""
    @State private var hoveredModel: String?
    @FocusState private var searching: Bool

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let matches = models.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(searching ? aiAccent : Color.secondary)
                TextField(lang.t("搜索或输入模型 ID", "Search or enter a model ID"), text: $search)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onAppear { searching = true }
                    .onSubmit {
                        if let exact = matches.first(where: { $0 == query }) { select(exact) }
                        else if let match = matches.first { select(match) }
                        else if !query.isEmpty { select(query) }
                    }
                if !search.isEmpty {
                    Button {
                        search = ""
                        searching = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lang.t("清空搜索", "Clear search"))
                }
            }
            .modifier(GlassMenuSearchField(focused: searching))

            if !matches.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches, id: \.self) { model in
                                option(model)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .frame(height: min(238, CGFloat(matches.count) * 34) - 2)
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    .onChange(of: search) { _, _ in
                        if let first = matches.first { proxy.scrollTo(first, anchor: .top) }
                    }
                }
            } else if query.isEmpty {
                Text(loading ? lang.t("正在加载模型…", "Loading models…")
                     : lang.t("暂无可选模型，可在上方输入模型 ID。", "No models available. Enter a model ID above."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(7)
            }
            if !query.isEmpty && !models.contains(query) {
                option(query, label: lang.t("使用「\(query)」", "Use “\(query)”"))
            }
        }
        .frame(width: 360)
        .padding(11)
        .glassPopoverSurface()
    }

    private func option(_ model: String, label: String? = nil) -> some View {
        let selected = model == selection
        let hovered = hoveredModel == model
        return Button { select(model) } label: {
            HStack(spacing: 8) {
                Text(verbatim: label ?? model)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if selected {
                    GlassMenuCheckmark()
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background { GlassMenuHighlight(hovered: hovered, selected: selected) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hoveredModel = model }
            else if hoveredModel == model { hoveredModel = nil }
        }
    }
}

private struct AIFieldLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 86, alignment: .leading)
    }
}

private struct AIChoiceButton: View {
    let icon: String
    let value: String?
    let placeholder: String
    @Binding var presented: Bool
    @State private var hovered = false

    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(aiAccent)
                Text(verbatim: value ?? placeholder)
                    .foregroundStyle(value == nil ? Color.secondary : Color.primary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(presented ? 180 : 0))
                    .foregroundStyle(presented || hovered ? aiAccent : Color.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 31)
            .glassFieldSurface(border: presented || hovered ? aiAccent.opacity(0.55) : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(value ?? placeholder)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: presented)
    }
}

private struct AIChoiceRow: View {
    let title: String
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                    if let detail {
                        Text(verbatim: detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if selected {
                    GlassMenuCheckmark()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: detail == nil ? 30 : 46)
            .background { GlassMenuHighlight(hovered: hovered, selected: selected) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}
