import Foundation
import Observation

struct AIModelRequest: Equatable {
    let baseURL: String
    let apiKey: String
    let enabled: Bool
    let refresh: Int

    init(_ config: AIConfig, refresh: Int = 0) {
        baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        enabled = config.isEnabled
        self.refresh = refresh
    }

    var config: AIConfig { AIConfig(isEnabled: enabled, baseURL: baseURL, apiKey: apiKey) }

    var canAutoLoad: Bool {
        guard enabled, let host = config.validEndpoint?.host?.lowercased() else { return false }
        return !apiKey.isEmpty || ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
    }
}

@MainActor @Observable
final class AIModelList {
    private(set) var models: [String] = []
    private(set) var error: String?
    private(set) var loading = false
    private var lastRequest: AIModelRequest?

    /// SwiftUI cancels the previous task on input changes or when leaving settings.
    func load(_ request: AIModelRequest, delay: Duration = .milliseconds(650),
              fetch: (AIConfig) async throws -> [String] = { try await AICommitService.listModels(config: $0) }) async {
        guard !Task.isCancelled else { return }
        let manual = lastRequest.map { $0.refresh != request.refresh } ?? false
        lastRequest = request
        loading = false
        models = []
        error = nil
        guard manual || request.canAutoLoad else { return }
        do {
            if !manual { try await Task.sleep(for: delay) }
            try Task.checkCancellation()
            guard request == lastRequest else { return }
            loading = true
            defer { if request == lastRequest { loading = false } }
            let result = try await fetch(request.config)
            guard !Task.isCancelled, request == lastRequest else { return }
            models = result
            if result.isEmpty {
                error = L10n.t("未找到模型，可手动输入模型 ID。", "No models found. Enter a model ID manually.")
            }
        } catch {
            guard !Task.isCancelled, request == lastRequest else { return }
            self.error = L10n.t("加载模型失败：\(error.localizedDescription)", "Failed to load models: \(error.localizedDescription)")
        }
    }
}
