import Foundation
import SwiftUI

enum AIProviderPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case ollama = "ollama"
    case openai = "openai"
    case deepseek = "deepseek"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        label(in: L10n.current)
    }

    func label(in lang: AppLanguage) -> String {
        switch self {
        case .ollama: return lang.t("Ollama 本地", "Ollama Local")
        case .openai: return lang.t("OpenAI", "OpenAI")
        case .deepseek: return lang.t("DeepSeek", "DeepSeek")
        case .custom: return lang.t("自定义兼容接口", "Custom Compatible API")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .ollama: return "http://localhost:11434/v1"
        case .openai: return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .custom: return "http://localhost:11434/v1"
        }
    }
}

struct AIConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = false
    var preset: AIProviderPreset = .ollama
    var baseURL: String = AIProviderPreset.ollama.defaultBaseURL
    var apiKey: String = ""
    var model: String = ""
    var systemPrompt: String = AIConfig.defaultSystemPrompt

    static let defaultSystemPromptZh = """
    你是一个专业的 Git 提交信息助手。请根据给定的 git diff 生成一条简洁、规范的 Conventional Commits 提交信息。
    要求：
    1. 第一行格式为 `<type>(<scope>): <简明中文描述>`（如 feat(ui): 优化仓库卡片状态徽标）。
    2. 总长度控制在 60 字以内，不要包含 Markdown 代码块、引号或多余解释。
    3. 如改动涉及多个重要点，可空一行后用 `- ` 列出最多 3 条要点。
    """

    static let defaultSystemPromptEn = """
    You are a professional Git commit message assistant. Generate a concise, well-formatted Conventional Commits message for the given git diff.
    Requirements:
    1. Format the first line as `<type>(<scope>): <concise English description>` (e.g. feat(ui): refine repository card status badges).
    2. Keep the subject line within 72 characters. Do not include Markdown code fences, quotes, or extra explanations.
    3. If the change covers multiple key points, add a blank line followed by up to 3 bullet points starting with `- `.
    """

    static let defaultSystemPrompt = defaultSystemPromptZh

    static func defaultSystemPrompt(for language: AppLanguage) -> String {
        switch language {
        case .zhHans: return defaultSystemPromptZh
        case .en: return defaultSystemPromptEn
        }
    }

    static func isBuiltInDefaultSystemPrompt(_ prompt: String) -> Bool {
        let normalized = prompt
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty
            || normalized == defaultSystemPromptZh
            || normalized == defaultSystemPromptEn
    }

    mutating func syncDefaultSystemPrompt(to language: AppLanguage) {
        if Self.isBuiltInDefaultSystemPrompt(systemPrompt) {
            systemPrompt = Self.defaultSystemPrompt(for: language)
        }
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var aiConfig: AIConfig = AIConfig()
    var aiProfiles: [AIProfile] = []
    var showCompactDashboard: Bool = false
    var autoRefreshEnabled: Bool = true
    var autoCheckUpdates: Bool = true
    var skippedUpdateVersion: String? = nil
    // Keep the resolved language for existing consumers and older versions of GitX.
    var language: AppLanguage
    var followsSystemLanguage: Bool
    var aiCommitLanguage: AppLanguage?
    var changesViewMode: ChangesViewMode = .staging
    var useChangesTreeView: Bool = false

    var effectiveCommitLanguage: AppLanguage { aiCommitLanguage ?? language }

    mutating func syncCommitPrompt() {
        let target = effectiveCommitLanguage
        aiConfig.syncDefaultSystemPrompt(to: target)
    }

    mutating func resetCommitPrompt() {
        aiConfig.systemPrompt = AIConfig.defaultSystemPrompt(for: effectiveCommitLanguage)
    }

    init(
        aiConfig: AIConfig? = nil,
        showCompactDashboard: Bool = false,
        autoRefreshEnabled: Bool = true,
        autoCheckUpdates: Bool = true,
        skippedUpdateVersion: String? = nil,
        language: AppLanguage? = nil,
        changesViewMode: ChangesViewMode = .staging,
        useChangesTreeView: Bool = false
    ) {
        self.aiConfig = aiConfig ?? AIConfig()
        self.followsSystemLanguage = language == nil
        self.showCompactDashboard = showCompactDashboard
        self.autoRefreshEnabled = autoRefreshEnabled
        self.autoCheckUpdates = autoCheckUpdates
        self.skippedUpdateVersion = skippedUpdateVersion
        self.language = language ?? AppLanguage.systemDefault()
        syncCommitPrompt()
        self.changesViewMode = changesViewMode
        self.useChangesTreeView = useChangesTreeView
    }

    private enum CodingKeys: String, CodingKey {
        case aiConfig
        case aiProfiles
        case showCompactDashboard
        case autoRefreshEnabled
        case autoCheckUpdates
        case skippedUpdateVersion
        case language
        case followsSystemLanguage
        case aiCommitLanguage
        case changesViewMode
        case useChangesTreeView
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedLanguage = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHans
        self.aiConfig = try container.decodeIfPresent(AIConfig.self, forKey: .aiConfig) ?? AIConfig()
        // Older files represented a fixed choice, including the legacy Chinese fallback.
        followsSystemLanguage = try container.decodeIfPresent(Bool.self, forKey: .followsSystemLanguage) ?? false
        aiCommitLanguage = try container.decodeIfPresent(AppLanguage.self, forKey: .aiCommitLanguage)
        self.aiProfiles = try container.decodeIfPresent([AIProfile].self, forKey: .aiProfiles) ?? []
        self.showCompactDashboard = try container.decodeIfPresent(Bool.self, forKey: .showCompactDashboard) ?? false
        self.autoRefreshEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoRefreshEnabled) ?? true
        self.autoCheckUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        self.skippedUpdateVersion = try container.decodeIfPresent(String.self, forKey: .skippedUpdateVersion)
        self.language = decodedLanguage
        syncCommitPrompt()
        self.changesViewMode = try container.decodeIfPresent(ChangesViewMode.self, forKey: .changesViewMode) ?? .staging
        self.useChangesTreeView = try container.decodeIfPresent(Bool.self, forKey: .useChangesTreeView) ?? false
    }
}
