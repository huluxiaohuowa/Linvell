import Foundation

enum ChangesViewMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case changelists = "changelists"
    case staging = "staging"

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .changelists: return lang.t("变更列表", "Changelists")
        case .staging: return lang.t("暂存区", "Staging")
        }
    }

    var icon: String {
        switch self {
        case .changelists: return "list.bullet.rectangle.portrait"
        case .staging: return "tray.and.arrow.down"
        }
    }
}

enum ChangeListCheckState: Equatable, Sendable {
    case none
    case partial
    case all
}

struct ChangeList: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var comment: String
    var accentIndex: Int
    var isDefault: Bool
    var isActive: Bool
    var isExcludedFromCommit: Bool
    var filePaths: [String]
    var isCollapsed: Bool

    init(
        id: UUID = UUID(),
        name: String,
        comment: String = "",
        accentIndex: Int = 1,
        isDefault: Bool = false,
        isActive: Bool = false,
        isExcludedFromCommit: Bool = false,
        filePaths: [String] = [],
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.comment = comment
        self.accentIndex = accentIndex
        self.isDefault = isDefault
        self.isActive = isActive
        self.isExcludedFromCommit = isExcludedFromCommit
        self.filePaths = filePaths
        self.isCollapsed = isCollapsed
    }

    func displayName(in lang: AppLanguage) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isDefault && (trimmed.isEmpty || trimmed == "Changes" || trimmed == "默认变更" || trimmed == "更改") {
            return lang.t("更改", "Changes")
        }
        return trimmed.isEmpty ? lang.t("未命名列表", "Untitled List") : trimmed
    }
}

struct RepoChangeListState: Codable, Equatable, Sendable {
    var lists: [ChangeList]

    static func initialDefault() -> RepoChangeListState {
        RepoChangeListState(lists: [
            ChangeList(
                name: "",
                accentIndex: 1,
                isDefault: true,
                isActive: true
            )
        ])
    }
}

struct ChangeListSection: Identifiable, Sendable {
    var id: UUID { list.id }
    let list: ChangeList
    let files: [GitFileChange]
    let allActiveFiles: [GitFileChange]
    let treeRows: [FlatFileTreeRow]
    let allTreeRows: [FlatFileTreeRow]
    let rememberedCleanCount: Int
}

enum ChangeListReconciler {
    /// Ensures exactly one default list, exactly one active list, and globally unique file path ownership
    /// (giving priority to protected `isExcludedFromCommit` lists when duplicates exist).
    static func normalize(_ state: RepoChangeListState) -> RepoChangeListState {
        var lists = state.lists
        if lists.isEmpty {
            return .initialDefault()
        }

        // Guarantee exactly one default list.
        if let firstDefaultIndex = lists.firstIndex(where: \.isDefault) {
            for idx in lists.indices where idx != firstDefaultIndex {
                lists[idx].isDefault = false
            }
        } else {
            lists[0].isDefault = true
        }

        // Guarantee exactly one active list.
        if let firstActiveIndex = lists.firstIndex(where: \.isActive) {
            for idx in lists.indices where idx != firstActiveIndex {
                lists[idx].isActive = false
            }
        } else if let defaultIndex = lists.firstIndex(where: \.isDefault) {
            lists[defaultIndex].isActive = true
        } else {
            lists[0].isActive = true
        }

        // Deduplicate paths globally, preferring protected lists first so remembered rules aren't shadowed.
        var claimed = Set<String>()
        let protectedIndices = lists.indices.filter { lists[$0].isExcludedFromCommit }
        let regularIndices = lists.indices.filter { !lists[$0].isExcludedFromCommit }

        for idx in protectedIndices + regularIndices {
            var uniquePaths: [String] = []
            uniquePaths.reserveCapacity(lists[idx].filePaths.count)
            for path in lists[idx].filePaths {
                guard !path.isEmpty, claimed.insert(path).inserted else { continue }
                uniquePaths.append(path)
            }
            lists[idx].filePaths = uniquePaths
        }

        return RepoChangeListState(lists: lists)
    }

    static func reconcile(state: RepoChangeListState, currentChanges: [GitFileChange]) -> RepoChangeListState {
        var normalized = normalize(state)
        let currentPathSet = Set(currentChanges.map(\.path))
        let untrackedPathSet = Set(currentChanges.filter(\.isUntracked).map(\.path))

        // Earlier versions grouped an untracked directory as one "dir/" entry.
        // Expand ordinary groups once, but retain directory rules for protected groups.
        var expanded = false
        let assignedPaths = Set(normalized.lists.flatMap(\.filePaths))
        for idx in normalized.lists.indices {
            let list = normalized.lists[idx]
            let directories = list.filePaths.filter { $0.hasSuffix("/") }
            guard !directories.isEmpty else { continue }
            let candidates = list.isExcludedFromCommit ? currentPathSet : untrackedPathSet
            let known = list.isExcludedFromCommit ? Set(list.filePaths) : assignedPaths
            let children = candidates.filter { path in
                !known.contains(path) && directories.contains { path.hasPrefix($0) }
            }
            if !children.isEmpty {
                normalized.lists[idx].filePaths.append(contentsOf: children.sorted())
                expanded = true
            }
        }
        if expanded { normalized = normalize(normalized) }

        // Remove clean files from regular lists; preserve remembered paths in protected lists.
        // Also release untracked files out of the default non-protected list so legacy persisted
        // JSON never leaves new untracked files stuck inside "Changes" instead of "New / Unversioned".
        for idx in normalized.lists.indices {
            if !normalized.lists[idx].isExcludedFromCommit {
                let isDefaultList = normalized.lists[idx].isDefault
                normalized.lists[idx].filePaths.removeAll { path in
                    if !currentPathSet.contains(path) { return true }
                    if isDefaultList && untrackedPathSet.contains(path) { return true }
                    return false
                }
            }
        }

        var assigned = Set<String>()
        for list in normalized.lists {
            assigned.formUnion(list.filePaths)
        }

        // Assign newly discovered tracked uncommitted paths to the active list.
        // Untracked files remain separate under "Unversioned Files" until explicitly moved/protected.
        if let activeIndex = normalized.lists.firstIndex(where: \.isActive) {
            for change in currentChanges where !change.isUntracked {
                if assigned.insert(change.path).inserted {
                    normalized.lists[activeIndex].filePaths.append(change.path)
                }
            }
        }

        return normalized
    }

    static func unversionedChanges(state: RepoChangeListState, currentChanges: [GitFileChange]) -> [GitFileChange] {
        var assigned = Set<String>()
        for list in state.lists {
            assigned.formUnion(list.filePaths)
        }
        return currentChanges.filter { $0.isUntracked && !assigned.contains($0.path) }
    }

    static func unassignFiles(_ paths: [String], in state: RepoChangeListState) -> RepoChangeListState {
        var normalized = normalize(state)
        let pathSet = Set(paths)
        guard !pathSet.isEmpty else { return normalized }
        for idx in normalized.lists.indices {
            normalized.lists[idx].filePaths.removeAll { pathSet.contains($0) }
        }
        return normalized
    }

    static func moveFiles(_ paths: [String], to targetListId: UUID, in state: RepoChangeListState) -> RepoChangeListState {
        var normalized = normalize(state)
        guard let targetIndex = normalized.lists.firstIndex(where: { $0.id == targetListId }) else {
            return normalized
        }

        var orderedUnique: [String] = []
        var seen = Set<String>()
        for path in paths where !path.isEmpty {
            if seen.insert(path).inserted {
                orderedUnique.append(path)
            }
        }
        guard !orderedUnique.isEmpty else { return normalized }

        for idx in normalized.lists.indices where idx != targetIndex {
            normalized.lists[idx].filePaths.removeAll { seen.contains($0) }
        }

        var existingInTarget = Set(normalized.lists[targetIndex].filePaths)
        for path in orderedUnique {
            if existingInTarget.insert(path).inserted {
                normalized.lists[targetIndex].filePaths.append(path)
            }
        }

        return normalized
    }

    static func setActive(listId: UUID, in state: RepoChangeListState) -> RepoChangeListState {
        var normalized = normalize(state)
        guard normalized.lists.contains(where: { $0.id == listId }) else {
            return normalized
        }
        for idx in normalized.lists.indices {
            normalized.lists[idx].isActive = (normalized.lists[idx].id == listId)
        }
        return normalized
    }

    static func deleteList(listId: UUID, in state: RepoChangeListState) -> RepoChangeListState {
        var normalized = normalize(state)
        guard let removeIndex = normalized.lists.firstIndex(where: { $0.id == listId }) else {
            return normalized
        }
        let target = normalized.lists[removeIndex]
        guard !target.isDefault else {
            return normalized
        }

        let orphanedPaths = target.filePaths
        let wasActive = target.isActive
        normalized.lists.remove(at: removeIndex)

        if let defaultIndex = normalized.lists.firstIndex(where: \.isDefault) {
            var existing = Set(normalized.lists[defaultIndex].filePaths)
            for path in orphanedPaths {
                if existing.insert(path).inserted {
                    normalized.lists[defaultIndex].filePaths.append(path)
                }
            }
            if wasActive {
                for idx in normalized.lists.indices {
                    normalized.lists[idx].isActive = (idx == defaultIndex)
                }
            }
        }

        return normalize(normalized)
    }

    static func pruneCleanRememberedPaths(listId: UUID, currentPathSet: Set<String>, in state: RepoChangeListState) -> RepoChangeListState {
        var normalized = normalize(state)
        guard let idx = normalized.lists.firstIndex(where: { $0.id == listId }) else {
            return normalized
        }
        normalized.lists[idx].filePaths.removeAll { !currentPathSet.contains($0) }
        return normalized
    }
}
