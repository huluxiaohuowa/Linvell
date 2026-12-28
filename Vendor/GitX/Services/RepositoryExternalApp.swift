import AppKit

enum RepositoryExternalApp: String, CaseIterable, Identifiable {
    case terminal = "com.apple.Terminal"
    case ghostty = "com.mitchellh.ghostty"
    case iTerm = "com.googlecode.iterm2"
    case grokBuild = "com.todesktop.230313mzl4w4u92"
    case vsCode = "com.microsoft.VSCode"
    case vsCodeInsiders = "com.microsoft.VSCodeInsiders"
    case vscodium = "com.vscodium"
    case antigravity = "com.google.antigravity"
    case zed = "dev.zed.Zed"
    case sublimeText = "com.sublimetext.4"
    case nova = "com.panic.Nova"

    var id: String { rawValue }

    func name(for applicationURL: URL?) -> String {
        switch self {
        case .terminal: "Terminal"
        case .ghostty: "Ghostty"
        case .iTerm: "iTerm2"
        case .grokBuild: applicationURL?.lastPathComponent.lowercased() == "cursor.app" ? "Cursor" : "Grok Build"
        case .vsCode: "VS Code"
        case .vsCodeInsiders: "VS Code Insiders"
        case .vscodium: "VSCodium"
        case .antigravity: "Antigravity"
        case .zed: "Zed"
        case .sublimeText: "Sublime Text"
        case .nova: "Nova"
        }
    }

    var icon: String {
        switch self {
        case .terminal, .ghostty, .iTerm: "terminal"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }

    func title(in lang: AppLanguage, applicationURL: URL) -> String {
        if self == .terminal { return lang.t("在系统终端中打开", "Open in Terminal") }
        let name = name(for: applicationURL)
        return lang.t("在 \(name) 中打开", "Open in \(name)")
    }

    func selectApplication(from candidates: [URL]) -> URL? {
        if self == .grokBuild {
            return candidates.first { $0.lastPathComponent.lowercased() == "grok build.app" }
                ?? candidates.first { $0.lastPathComponent.lowercased() == "cursor.app" }
        }
        return candidates.first
    }

    @MainActor
    var applicationURL: URL? {
        selectApplication(from: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: rawValue).filter { url in
            FileManager.default.fileExists(atPath: url.path) && Bundle(url: url)?.bundleIdentifier == rawValue
        })
    }

    struct Installed: Equatable, Identifiable {
        let app: RepositoryExternalApp
        let url: URL

        var id: RepositoryExternalApp { app }
    }

    static func installed(resolve: (Self) -> URL?) -> [Installed] {
        allCases.compactMap { app in
            resolve(app).map { Installed(app: app, url: $0) }
        }
    }
}
