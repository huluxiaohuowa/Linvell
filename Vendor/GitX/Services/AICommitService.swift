import Foundation

enum AICommitError: LocalizedError {
    case disabled
    case invalidEndpoint
    case missingModel
    case emptyDiff
    case apiError(String)

    var errorDescription: String? {
        switch self {
        case .disabled: return L10n.t("尚未启用 AI 提交信息助手，请在设置中开启并配置接口。", "AI Commit Assistant is disabled. Enable and configure it in Settings.")
        case .invalidEndpoint: return L10n.t("AI 接口地址无效，请检查设置中的 Base URL。", "Invalid AI endpoint URL. Check Base URL in Settings.")
        case .missingModel: return L10n.t("请先在 AI 助手设置中选择模型。", "Select a model in AI Assistant settings first.")
        case .emptyDiff: return L10n.t("当前没有已暂存（Staged）的改动可用于生成提交信息。", "No staged changes available to generate a commit message.")
        case let .apiError(msg): return msg
        }
    }
}

enum AICommitService {
    static func listModels(config: AIConfig, session: URLSession = .shared) async throws -> [String] {
        let request = try makeRequest(config: config, resource: "/models")
        let (data, statusCode) = try await response(for: request, session: session)
        let json = try responseObject(from: data, statusCode: statusCode, apiKey: authorizationKey(config))
        guard let models = json["data"] as? [[String: Any]],
              models.allSatisfy({ ($0["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }) else {
            throw AICommitError.apiError(L10n.t("接口未返回有效的模型列表。", "The API did not return a valid model list."))
        }
        return Set(models.compactMap { $0["id"] as? String }).sorted()
    }

    static func commitUserPrompt(for trimmedDiff: String, language: AppLanguage, explicitLanguage: Bool = false) -> String {
        if explicitLanguage {
            return language.t("请根据以下 git diff 用简体中文生成提交信息。", "Generate a commit message in English for the following git diff.")
                + "\n\n" + trimmedDiff
        }
        switch language {
        case .zhHans:
            return "请根据以下 git diff 生成提交信息：\n\n\(trimmedDiff)"
        case .en:
            return "Generate a commit message for the following git diff:\n\n\(trimmedDiff)"
        }
    }

    static func connectionTestPrompts(for language: AppLanguage) -> (system: String, user: String) {
        switch language {
        case .zhHans:
            return ("你是连通性测试助手。", "请只回复 OK")
        case .en:
            return ("You are a connectivity test assistant.", "Please reply with OK only.")
        }
    }

    static func generateCommitMessage(
        diff: String,
        config: AIConfig,
        language: AppLanguage = L10n.current,
        explicitLanguage: Bool = false
    ) async throws -> String {
        guard config.isEnabled else { throw AICommitError.disabled }
        let trimmedDiff = diff.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDiff.isEmpty else { throw AICommitError.emptyDiff }

        return try await sendChatCompletion(
            config: config,
            systemPrompt: config.systemPrompt,
            userPrompt: commitUserPrompt(for: trimmedDiff, language: language, explicitLanguage: explicitLanguage)
        )
    }

    static func testConnection(
        config: AIConfig,
        language: AppLanguage = L10n.current
    ) async throws -> String {
        let prompts = connectionTestPrompts(for: language)
        let reply = try await sendChatCompletion(
            config: config,
            systemPrompt: prompts.system,
            userPrompt: prompts.user
        )
        return reply
    }

    private static func sendChatCompletion(
        config: AIConfig,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AICommitError.missingModel }
        var request = try makeRequest(config: config, resource: "/chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, statusCode) = try await response(for: request, session: .shared)
        return try parseContent(from: data, statusCode: statusCode, apiKey: authorizationKey(config))
    }

    private static func authorizationKey(_ config: AIConfig) -> String {
        config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeRequest(config: AIConfig, resource: String) throws -> URLRequest {
        guard var components = config.validEndpoint else {
            throw AICommitError.invalidEndpoint
        }
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") {
            path.removeLast("/chat/completions".count)
        }
        components.percentEncodedPath = path + resource
        components.fragment = nil
        guard let url = components.url else { throw AICommitError.invalidEndpoint }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let key = authorizationKey(config)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func response(for request: URLRequest, session: URLSession) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AICommitError.apiError(L10n.t("未收到有效的 HTTP 响应", "No valid HTTP response received"))
        }
        return (data, http.statusCode)
    }

    /// 解析 /chat/completions 响应内容。
    /// 标准 OpenAI 格式直接取顶层 choices；部分代理网关会把完整响应包在
    /// `{ "body": {...}, "headers": {...}, "status_code": 200 }` 外壳里，这里做兼容解包。
    static func parseContent(from data: Data, statusCode: Int = 200, apiKey: String = "") throws -> String {
        let json = try responseObject(from: data, statusCode: statusCode, apiKey: apiKey)
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AICommitError.apiError(L10n.t("无法解析模型返回内容", "Failed to parse model response"))
        }

        return content
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func responseObject(from data: Data, statusCode: Int, apiKey: String) throws -> [String: Any] {
        guard (200...299).contains(statusCode) else {
            throw responseError(statusCode: statusCode, body: String(decoding: data, as: UTF8.self), apiKey: apiKey)
        }

        guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AICommitError.apiError(L10n.t("无法解析模型返回内容", "Failed to parse model response"))
        }

        if let statusCode = raw["status_code"] as? Int, !(200...299).contains(statusCode) {
            let details: String
            if let body = raw["body"] as? [String: Any],
               let bodyData = try? JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes]) {
                details = String(decoding: bodyData, as: UTF8.self)
            } else if let body = raw["body"] as? String {
                details = body
            } else {
                details = ""
            }
            throw responseError(statusCode: statusCode, body: details, apiKey: apiKey)
        }
        if raw["choices"] == nil, raw["data"] == nil, let body = raw["body"] as? [String: Any] {
            return body
        }
        return raw
    }

    private static func responseError(statusCode: Int, body: String, apiKey: String) -> AICommitError {
        let summary = L10n.t("接口返回错误 \(statusCode)", "API error \(statusCode)")
        guard !body.isEmpty else { return .apiError(summary) }

        let details = apiKey.isEmpty ? body : body.replacingOccurrences(of: apiKey, with: "[REDACTED]")
        return .apiError("\(summary)\n\(details)")
    }
}
