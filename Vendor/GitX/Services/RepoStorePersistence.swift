import Foundation

struct PersistedRepoCatalog: Codable, Sendable {
    var groups: [RepositoryGroup]
    var repositories: [SavedRepository]
    var openTabRepoIds: [UUID]? = nil
    var pinnedTabRepoIds: [UUID]? = nil
}

final class RepoStorePersistence: Sendable {
    static let shared = RepoStorePersistence()

    let route: SSHGitRoute?
    let baseDirectory: URL
    var hasCatalog: Bool { FileManager.default.fileExists(atPath:catalogURL.path) }
    private var catalogURL: URL { baseDirectory.appendingPathComponent("repositories.json") }
    private var settingsURL: URL { baseDirectory.appendingPathComponent("settings.json") }
    private var iconsDirectory: URL { baseDirectory.appendingPathComponent("repo-icons", isDirectory: true) }
    private var changelistsDirectory: URL { baseDirectory.appendingPathComponent("changelists", isDirectory: true) }

    init(baseDirectory: URL? = nil,route:SSHGitRoute? = nil) {
        self.route = route
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.baseDirectory = appSupport.appendingPathComponent("Linvell/Git", isDirectory: true)
        }
    }

    private func ensureDirectory() throws {
        if !FileManager.default.fileExists(atPath: baseDirectory.path) {
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        }
    }

    func loadCatalog() -> PersistedRepoCatalog {
        guard let data = try? Data(contentsOf: catalogURL) else {
            return PersistedRepoCatalog(groups: [], repositories: [])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var catalog = (try? decoder.decode(PersistedRepoCatalog.self, from: data))
            ?? PersistedRepoCatalog(groups: [], repositories: [])
        if let route {
            for i in catalog.repositories.indices {
                catalog.repositories[i].path = route.wrap(catalog.repositories[i].path)
            }
        }
        return catalog
    }

    func saveCatalog(_ catalog: PersistedRepoCatalog) {
        do {
            try ensureDirectory()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            var catalog = catalog
            if route != nil {
                for i in catalog.repositories.indices {
                    catalog.repositories[i].path = SSHGitRoute.path(catalog.repositories[i].path)
                }
            }
            let data = try encoder.encode(catalog)
            try data.write(to: catalogURL, options: .atomic)
        } catch {
            NSLog("GitX RepoStorePersistence saveCatalog error: \(error.localizedDescription)")
        }
    }

    func loadSettings(defaultLanguage: AppLanguage = AppLanguage.systemDefault()) -> AppSettings {
        var settings = (try? JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: settingsURL))) ?? AppSettings()
        if settings.followsSystemLanguage {
            settings.language = defaultLanguage
            settings.syncCommitPrompt()
        }
        return settings
    }

    func saveSettings(_ settings: AppSettings) {
        do {
            try ensureDirectory()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: settingsURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: settingsURL.path
            )
        } catch {
            NSLog("GitX RepoStorePersistence saveSettings error: \(error.localizedDescription)")
        }
    }

    // MARK: - Custom Repository Icons

    func iconPath(for fileName: String?) -> String? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return iconsDirectory.appendingPathComponent(fileName).path
    }

    func saveRepoIcon(from sourceURL: URL, for repoId: UUID, replacing oldFileName: String?) throws -> String {
        if !FileManager.default.fileExists(atPath: iconsDirectory.path) {
            try FileManager.default.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
        }
        let (pngData, image) = try RepoIconProcessor.makeNormalizedPNGData(from: sourceURL)
        let newFileName = "\(repoId.uuidString)-\(UUID().uuidString.prefix(8)).png"
        let destinationURL = iconsDirectory.appendingPathComponent(newFileName)
        try pngData.write(to: destinationURL, options: .atomic)
        RepoIconCache.shared.store(image, for: destinationURL.path)

        if let oldFileName, oldFileName != newFileName {
            deleteRepoIcon(fileName: oldFileName)
        }
        return newFileName
    }

    func deleteRepoIcon(fileName: String?) {
        guard let path = iconPath(for: fileName) else { return }
        RepoIconCache.shared.remove(for: path)
        if FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    // MARK: - History layout

    private func historyLayoutURL(for repoId: UUID) -> URL {
        baseDirectory.appendingPathComponent("history-layout-\(repoId.uuidString).json")
    }

    func loadHistoryLayout(for repoId: UUID) -> HistoryPaneLayout {
        guard let data = try? Data(contentsOf: historyLayoutURL(for: repoId)),
              var layout = try? JSONDecoder().decode(HistoryPaneLayout.self, from: data) else {
            return HistoryPaneLayout()
        }
        if let fraction = layout.graphFraction, fraction <= 0 || fraction >= 1 {
            layout.graphFraction = nil
        }
        if let width = layout.fileListWidth, width <= 0 || width > HistoryPaneLayout.maxFileListWidth {
            layout.fileListWidth = nil
        }
        if let width = layout.refDrawerWidth {
            layout.refDrawerWidth = width.isFinite && width > 0
                ? min(WorkspaceLayoutMetrics.refDrawerMaxWidth, max(WorkspaceLayoutMetrics.refDrawerMinWidth, width))
                : nil
        }
        return layout
    }

    func saveHistoryLayout(_ layout: HistoryPaneLayout, for repoId: UUID) {
        do {
            try ensureDirectory()
            try JSONEncoder().encode(layout).write(to: historyLayoutURL(for: repoId), options: .atomic)
        } catch {
            NSLog("Failed to save history layout: \(error.localizedDescription)")
        }
    }

    func deleteHistoryLayout(for repoId: UUID) {
        try? FileManager.default.removeItem(at: historyLayoutURL(for: repoId))
    }

    // MARK: - Per-Repository Changelists

    private func changeListURL(for repoId: UUID) -> URL {
        changelistsDirectory.appendingPathComponent("\(repoId.uuidString).json")
    }

    func loadChangeListState(for repoId: UUID) -> RepoChangeListState {
        let url = changeListURL(for: repoId)
        guard let data = try? Data(contentsOf: url) else {
            return .initialDefault()
        }
        guard let decoded = try? JSONDecoder().decode(RepoChangeListState.self, from: data) else {
            return .initialDefault()
        }
        return ChangeListReconciler.normalize(decoded)
    }

    func saveChangeListState(_ state: RepoChangeListState, for repoId: UUID) {
        do {
            if !FileManager.default.fileExists(atPath: changelistsDirectory.path) {
                try FileManager.default.createDirectory(at: changelistsDirectory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(ChangeListReconciler.normalize(state))
            try data.write(to: changeListURL(for: repoId), options: .atomic)
        } catch {
            NSLog("GitX RepoStorePersistence saveChangeListState error: \(error.localizedDescription)")
        }
    }

    func deleteChangeListState(for repoId: UUID) {
        let url = changeListURL(for: repoId)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
