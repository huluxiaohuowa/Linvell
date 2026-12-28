import Foundation

/// Named snapshots keep edits to the current connection separate from saved accounts.
/// The assistant switch and commit instructions are shared across accounts.
struct AIProfile: Codable, Equatable, Identifiable, Sendable {
    let name: String
    let preset: AIProviderPreset
    let baseURL: String
    let apiKey: String
    let model: String

    var id: String { name }

    init(name: String, config: AIConfig) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        preset = config.preset
        baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension AppSettings {
    var currentAIProfile: AIProfile? {
        aiProfiles.first { $0 == AIProfile(name: $0.name, config: aiConfig) }
    }

    var suggestedAIProfileName: String {
        guard let host = aiConfig.validEndpoint?.host else { return "" }
        let existing = Set(aiProfiles.map(\.name))
        if !existing.contains(host) { return host }
        var number = 2
        while existing.contains("\(host) (\(number))") { number += 1 }
        return "\(host) (\(number))"
    }

    mutating func saveAIProfile(named name: String) {
        let profile = AIProfile(name: name, config: aiConfig)
        guard !profile.name.isEmpty, !profile.model.isEmpty, aiConfig.validEndpoint != nil else { return }
        if let index = aiProfiles.firstIndex(where: { $0.id == profile.id }) {
            aiProfiles[index] = profile
        } else {
            aiProfiles.append(profile)
        }
    }

    mutating func selectAIProfile(_ profile: AIProfile) {
        aiConfig = AIConfig(isEnabled: aiConfig.isEnabled, preset: profile.preset,
                            baseURL: profile.baseURL, apiKey: profile.apiKey,
                            model: profile.model, systemPrompt: aiConfig.systemPrompt)
    }

    mutating func startNewAIProfile() {
        aiConfig = AIConfig(isEnabled: aiConfig.isEnabled, preset: .custom, baseURL: "",
                            systemPrompt: aiConfig.systemPrompt)
    }

    mutating func deleteAIProfile(_ profile: AIProfile) {
        if currentAIProfile?.id == profile.id { startNewAIProfile() }
        aiProfiles.removeAll { $0.id == profile.id }
    }
}

extension AIConfig {
    var validEndpoint: URLComponents? {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: base),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.url != nil else { return nil }
        return parts
    }

    mutating func editBaseURL(_ value: String) {
        let previous = validEndpoint
        baseURL = value
        let next = validEndpoint
        // Never send the previous account's key to a different origin on auto-refresh.
        if let previous, previous.scheme?.lowercased() != next?.scheme?.lowercased()
            || previous.host?.lowercased() != next?.host?.lowercased()
            || previous.port != next?.port {
            apiKey = ""
        }
        if previous != next { model = "" }
    }

    mutating func editAPIKey(_ value: String) {
        if apiKey.trimmingCharacters(in: .whitespacesAndNewlines) != value.trimmingCharacters(in: .whitespacesAndNewlines) {
            model = ""
        }
        apiKey = value
    }
}
