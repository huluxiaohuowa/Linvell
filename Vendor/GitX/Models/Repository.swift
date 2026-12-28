import Foundation

struct RepositoryGroup: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var isExpanded: Bool
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, isExpanded: Bool = true, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.isExpanded = isExpanded
        self.sortOrder = sortOrder
    }
}

struct SavedRepository: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var path: String
    var groupId: UUID?
    var accentIndex: Int
    var addedAt: Date
    var isPinned: Bool
    var iconFileName: String?
    var parentRepositoryId: UUID? = nil

    var isLinkedWorktree: Bool { parentRepositoryId != nil }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case groupId
        case accentIndex
        case addedAt
        case isPinned
        case iconFileName
        case parentRepositoryId
    }

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        groupId: UUID? = nil,
        accentIndex: Int? = nil,
        addedAt: Date = Date(),
        isPinned: Bool = false,
        iconFileName: String? = nil,
        parentRepositoryId: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.groupId = groupId
        self.accentIndex = accentIndex ?? Self.stableAccentIndex(for: name)
        self.addedAt = addedAt
        self.isPinned = isPinned
        self.iconFileName = iconFileName
        self.parentRepositoryId = parentRepositoryId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let decodedName = try container.decode(String.self, forKey: .name)
        self.name = decodedName
        self.path = try container.decode(String.self, forKey: .path)
        self.groupId = try container.decodeIfPresent(UUID.self, forKey: .groupId)
        self.accentIndex = try container.decodeIfPresent(Int.self, forKey: .accentIndex) ?? Self.stableAccentIndex(for: decodedName)
        self.addedAt = try container.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.iconFileName = try container.decodeIfPresent(String.self, forKey: .iconFileName)
        self.parentRepositoryId = try container.decodeIfPresent(UUID.self, forKey: .parentRepositoryId)
    }

    static func stableAccentIndex(for seed: String) -> Int {
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash % 8)
    }

    func matchesSearch(_ normalizedQuery: String) -> Bool {
        normalizedQuery.isEmpty || name.lowercased().contains(normalizedQuery)
            || path.lowercased().contains(normalizedQuery)
    }

    var abbreviatedPath: String {
        if SSHGitRoute.matches(path) { return SSHGitRoute.display(path) }
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

struct RepositoryStatusSummary: Equatable, Sendable {
    var currentBranch: String
    var upstream: String?
    var stagedCount: Int
    var unstagedCount: Int
    var untrackedCount: Int
    var conflictedCount: Int
    var aheadCount: Int
    var behindCount: Int
    var isMissing: Bool
    var isDetachedHead: Bool
    var lastCommitHash: String?
    var lastCommitSubject: String?
    var lastCommitDate: Date?
    var remoteURL: String?

    init(
        currentBranch: String = "main",
        upstream: String? = nil,
        stagedCount: Int = 0,
        unstagedCount: Int = 0,
        untrackedCount: Int = 0,
        conflictedCount: Int = 0,
        aheadCount: Int = 0,
        behindCount: Int = 0,
        isMissing: Bool = false,
        isDetachedHead: Bool = false,
        lastCommitHash: String? = nil,
        lastCommitSubject: String? = nil,
        lastCommitDate: Date? = nil,
        remoteURL: String? = nil
    ) {
        self.currentBranch = currentBranch
        self.upstream = upstream
        self.stagedCount = stagedCount
        self.unstagedCount = unstagedCount
        self.untrackedCount = untrackedCount
        self.conflictedCount = conflictedCount
        self.aheadCount = aheadCount
        self.behindCount = behindCount
        self.isMissing = isMissing
        self.isDetachedHead = isDetachedHead
        self.lastCommitHash = lastCommitHash
        self.lastCommitSubject = lastCommitSubject
        self.lastCommitDate = lastCommitDate
        self.remoteURL = remoteURL
    }

    var totalDirtyCount: Int {
        stagedCount + unstagedCount + untrackedCount + conflictedCount
    }

    var hasUnpushed: Bool {
        aheadCount > 0
    }

    var isClean: Bool {
        !isMissing && totalDirtyCount == 0
    }

    static let missing = RepositoryStatusSummary(
        currentBranch: "—",
        isMissing: true
    )
}

enum RepoFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case dirty = "有改动"
    case unpushed = "待推送"
    case missing = "失效"

    var id: String { rawValue }

    func matches(_ summary: RepositoryStatusSummary?) -> Bool {
        switch self {
        case .all: return true
        case .dirty: return summary?.isMissing != true && (summary?.totalDirtyCount ?? 0) > 0
        case .unpushed: return summary?.isMissing != true && summary?.hasUnpushed == true
        case .missing: return summary?.isMissing == true
        }
    }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .all: return lang.t("全部", "All")
        case .dirty: return lang.t("有改动", "Modified")
        case .unpushed: return lang.t("待推送", "Unpushed")
        case .missing: return lang.t("失效", "Missing")
        }
    }
}

/// Counts cover all top-level repositories. Search and the active filter
/// narrow only the visible list, preserving catalog order.
struct RepositoryDashboardSnapshot {
    private(set) var totalCount = 0
    private(set) var dirtyCount = 0
    private(set) var unpushedCount = 0
    private(set) var missingCount = 0
    private(set) var filtered: [SavedRepository] = []

    init(repositories: [SavedRepository], summaries: [UUID: RepositoryStatusSummary],
         filter: RepoFilter, searchText: String) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered.reserveCapacity(repositories.count)
        for repo in repositories where !repo.isLinkedWorktree {
            let summary = summaries[repo.id]
            totalCount += 1
            if RepoFilter.dirty.matches(summary) { dirtyCount += 1 }
            if RepoFilter.unpushed.matches(summary) { unpushedCount += 1 }
            if RepoFilter.missing.matches(summary) { missingCount += 1 }
            if filter.matches(summary) && repo.matchesSearch(query) {
                filtered.append(repo)
            }
        }
    }

    func count(for filter: RepoFilter) -> Int {
        switch filter {
        case .all: return totalCount
        case .dirty: return dirtyCount
        case .unpushed: return unpushedCount
        case .missing: return missingCount
        }
    }
}

enum NavigationDestination: Hashable, Sendable {
    case dashboard
    case globalStats
    case repository(UUID)
}
