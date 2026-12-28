import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    @State private var selectedTab: SettingsTab = .general
    @State private var gitVersionText = ""
    @State private var gitPathText = ""
    @State private var testResultText: String?
    @State private var testSucceeded = false
    @State private var isTestingAI = false
    @State private var modelList = AIModelList()
    @State private var modelRefresh = 0

    private enum SettingsTab: String, CaseIterable, Identifiable {
        case general
        case ai

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "gearshape.fill"
            case .ai: return "sparkles"
            }
        }

        func title(in lang: AppLanguage) -> String {
            switch self {
            case .general: return lang.t("通用", "General")
            case .ai: return lang.t("AI 助手", "AI Assistant")
            }
        }
    }

    private var accentIndex: Int {
        selectedTab == .general ? 1 : 5
    }

    var body: some View {
        ZStack {
            GitXTheme.editor.canvas

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(GitXTheme.accentGradient(for: accentIndex))
                                .frame(width: 24, height: 24)
                                .shadow(color: GitXTheme.accentColor(for: accentIndex).opacity(0.32), radius: 5, x: 0, y: 2)
                            Image(systemName: selectedTab.icon)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text(lang.t("设置", "Settings"))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                    }

                    Spacer()

                    GlassPillSegmentedControl(
                        options: SettingsTab.allCases,
                        selection: $selectedTab,
                        label: { $0.title(in: lang) },
                        icon: { $0.icon }
                    )
                    .fixedSize()
                }
                .padding(.leading, 20)
                .padding(.trailing, 20)
                .padding(.top, 8)
                .padding(.bottom, 6)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch selectedTab {
                        case .general:
                            generalContent
                                .transition(.opacity.combined(with: .offset(y: 4)))
                        case .ai:
                            aiContent
                                .transition(.opacity.combined(with: .offset(y: 4)))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .frame(width: 620, height: 520)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: selectedTab)
        .onChange(of: store.settings.aiConfig) { _, _ in
            testResultText = nil
        }
        .task {
            gitPathText = await GitRunner.shared.gitPath ?? ""
            gitVersionText = await GitRunner.shared.versionString()
        }
    }

    private struct LanguageOption: Hashable, Identifiable {
        let language: AppLanguage?
        var id: AppLanguage? { language }
        static let options = [LanguageOption(language: nil)] + AppLanguage.allCases.map { LanguageOption(language: $0) }
    }

    private func languagePicker(
        automatic: String, selection: AppLanguage?, onChange: @escaping (AppLanguage?) -> Void
    ) -> some View {
        GlassPillSegmentedControl(
            options: LanguageOption.options,
            selection: Binding(
                get: { LanguageOption(language: selection) },
                set: { onChange($0.language) }
            ),
            label: { $0.language?.displayName ?? automatic }
        )
        .fixedSize()
    }

    // MARK: - General Tab

    private var generalContent: some View {
        @Bindable var bindableStore = store

        return VStack(alignment: .leading, spacing: 14) {
            // Card 1: Appearance & Experience
            VStack(alignment: .leading, spacing: 14) {
                SettingsCardHeader(
                    title: lang.t("外观与体验", "Appearance & Experience"),
                    icon: "paintbrush.fill",
                    tint: Color(hex: 0x4A8EF7)
                )

                // Language Row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("界面语言", "Language"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(lang.t("实时切换全应用显示语言", "Switch app display language immediately"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    languagePicker(
                        automatic: lang.t("跟随系统", "System"),
                        selection: store.settings.followsSystemLanguage ? nil : store.settings.language,
                        onChange: { store.setLanguage($0) }
                    )
                }

                cardDivider

                // Changes View Mode Row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("文件状态视图", "Changes View Mode"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(lang.t("选择 Git 原生暂存区或文件级变更列表分组", "Choose Git staging area or file-level changelists"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    GlassPillSegmentedControl(
                        options: ChangesViewMode.allCases,
                        selection: Binding(
                            get: { store.settings.changesViewMode },
                            set: { newMode in
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    store.setChangesViewMode(newMode)
                                }
                            }
                        ),
                        label: { $0.title(in: lang) },
                        icon: { $0.icon }
                    )
                    .fixedSize()
                }

                cardDivider

                // Auto Refresh Row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("自动监听本地文件改动", "Auto-watch Local Changes"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(lang.t("通过 FSEvents 实时刷新工作区状态", "Refresh workspace status via FSEvents"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Toggle("", isOn: $bindableStore.settings.autoRefreshEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Color(hex: 0x4A8EF7))
                        .onChange(of: store.settings.autoRefreshEnabled) { _, _ in
                            store.saveSettings()
                        }
                }
            }
            .glassCard(cornerRadius: 18, padding: 16)

            // Card 2: Git Environment
            VStack(alignment: .leading, spacing: 14) {
                SettingsCardHeader(
                    title: lang.t("Git 环境", "Git Environment"),
                    icon: "terminal.fill",
                    tint: Color(hex: 0x39B87A)
                )

                HStack(spacing: 12) {
                    Text(lang.t("Git 路径", "Git Path"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if gitPathText.isEmpty {
                        StatusBadgePill(
                            text: lang.t("未检测到", "Not detected"),
                            icon: "exclamationmark.triangle.fill",
                            tint: Color(hex: 0xF59E0B)
                        )
                    } else {
                        Text(gitPathText)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule(style: .continuous))
                    }
                }

                cardDivider

                HStack(spacing: 12) {
                    Text(lang.t("Git 版本", "Git Version"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(gitVersionText.isEmpty ? lang.t("检测中...", "Detecting...") : gitVersionText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: Capsule(style: .continuous))
                }
            }
            .glassCard(cornerRadius: 18, padding: 16)

            Text("GitX · © 2026 zcnovice · MIT").font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - AI Assistant Tab

    private var aiContent: some View {
        @Bindable var bindableStore = store
        let aiTint = GitXTheme.accentColor(for: 5)
        let request = AIModelRequest(store.settings.aiConfig, refresh: modelRefresh)

        return VStack(alignment: .leading, spacing: 14) {
            // Card 1: AI Commit Message Generation
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    SettingsCardHeader(
                        title: lang.t("AI 自动生成提交信息", "AI Commit Message Generation"),
                        icon: "sparkles",
                        tint: aiTint
                    )
                    Spacer()
                    Toggle("", isOn: $bindableStore.settings.aiConfig.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(aiTint)
                        .onChange(of: store.settings.aiConfig.isEnabled) { _, _ in
                            store.saveSettings()
                        }
                }

                AIProfileRow()

                // Service Preset Row
                HStack(spacing: 12) {
                    Text(lang.t("服务预设", "Provider Preset"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    GlassPillSegmentedControl(
                        options: AIProviderPreset.allCases,
                        selection: Binding(
                            get: { store.settings.aiConfig.preset },
                            set: { newPreset in
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    guard store.settings.aiConfig.preset != newPreset else { return }
                                    store.settings.aiConfig.preset = newPreset
                                    store.settings.aiConfig.editBaseURL(newPreset == .custom ? "" : newPreset.defaultBaseURL)
                                    store.saveSettings()
                                }
                            }
                        ),
                        label: { presetShortLabel($0) }
                    )
                    .fixedSize()
                }

                cardDivider

                // Styled Input Fields
                VStack(spacing: 10) {
                    SettingsInputRow(label: "Base URL") {
                        TextField("http://localhost:11434/v1", text: Binding(
                            get: { store.settings.aiConfig.baseURL },
                            set: { store.settings.aiConfig.editBaseURL($0); store.saveSettings() }
                        ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    SettingsInputRow(label: "API Key") {
                        SecureField(
                            lang.t("Ollama 本地可留空", "Optional for local Ollama"),
                            text: Binding(
                                get: { store.settings.aiConfig.apiKey },
                                set: { store.settings.aiConfig.editAPIKey($0); store.saveSettings() }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                    }

                    AIModelRow(selection: Binding(
                        get: { store.settings.aiConfig.model },
                        set: { store.settings.aiConfig.model = $0; store.saveSettings() }
                    ), list: modelList) {
                        modelRefresh += 1
                    }
                }

                if let error = modelList.error {
                    aiErrorDetails(error)
                }

                cardDivider

                // Test Connection Row
                HStack(spacing: 10) {
                    Button {
                        Task { await testAIConnection() }
                    } label: {
                        HStack(spacing: 6) {
                            if isTestingAI {
                                ProgressView()
                                    .controlSize(.mini)
                                    .colorInvert()
                                    .brightness(1)
                            } else {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            Text(isTestingAI ? lang.t("测试中...", "Testing...") : lang.t("测试连接", "Test Connection"))
                        }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle(accentIndex: 5, size: .regular))
                    .disabled(isTestingAI || store.settings.aiConfig.model.isEmpty || store.settings.aiConfig.validEndpoint == nil)

                    if testSucceeded, let testResultText {
                        StatusBadgePill(
                            text: testResultText,
                            icon: "checkmark.circle.fill",
                            tint: Color(hex: 0x10B981)
                        )
                    }

                    Spacer()
                }

                if !testSucceeded, let testResultText {
                    aiErrorDetails(testResultText)
                }
            }
            .glassCard(cornerRadius: 18, padding: 16)

            // Card 2: System Prompt
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(lang.t("提交信息语言", "Commit language"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    languagePicker(
                        automatic: lang.t("跟随界面", "Match app"),
                        selection: store.settings.aiCommitLanguage,
                        onChange: { store.setAICommitLanguage($0) }
                    )
                }

                cardDivider

                HStack(spacing: 10) {
                    SettingsCardHeader(
                        title: lang.t("系统提示词", "System Prompt"),
                        icon: "text.alignleft",
                        tint: aiTint
                    )
                    Spacer()
                    Button {
                        store.settings.resetCommitPrompt()
                        store.saveSettings()
                    } label: {
                        Label(lang.t("恢复默认", "Reset Default"), systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(size: .compact))
                }

                TextEditor(text: $bindableStore.settings.aiConfig.systemPrompt)
                    .font(.system(size: 11.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(height: 132)
                    .padding(10)
                    .glassFieldSurface()
                    .onChange(of: store.settings.aiConfig.systemPrompt) { _, _ in
                        store.saveSettings()
                    }
            }
            .glassCard(cornerRadius: 18, padding: 16)
        }
        .task(id: request) {
            await modelList.load(request)
        }
    }

    // MARK: - Helpers

    private func aiErrorDetails(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            Text(verbatim: message)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color(hex: 0xEF4444))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: 0xEF4444).opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(GitXTheme.cardBorder(scheme: scheme))
            .frame(height: 1)
    }

    private func presetShortLabel(_ preset: AIProviderPreset) -> String {
        switch preset {
        case .ollama: return "Ollama"
        case .openai: return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .custom: return lang.t("自定义", "Custom")
        }
    }

    private func testAIConnection() async {
        let config = store.settings.aiConfig
        isTestingAI = true
        testResultText = nil
        testSucceeded = false
        defer { isTestingAI = false }
        do {
            let reply = try await AICommitService.testConnection(
                config: config,
                language: store.settings.language
            )
            guard config == store.settings.aiConfig else { return }
            testSucceeded = true
            testResultText = lang.t("连接成功：\(reply.prefix(40))", "Connected: \(reply.prefix(40))")
        } catch {
            guard config == store.settings.aiConfig else { return }
            testSucceeded = false
            testResultText = lang.t("失败：\(error.localizedDescription)", "Failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Reusable Theme Components

private struct SettingsCardHeader: View {
    let title: String
    let icon: String
    let tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(scheme == .dark ? 0.22 : 0.13))
                    .frame(width: 24, height: 24)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
        }
    }
}

private struct SettingsInputRow<Field: View>: View {
    let label: String
    @ViewBuilder let field: Field
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            field
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .glassFieldSurface()
        }
    }
}
