import Foundation

enum GitChangeKind: String, Codable, Hashable, Sendable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case copied = "C"
    case untracked = "?"
    case unmerged = "U"

    var label: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .deleted: return "D"
        case .renamed: return "R"
        case .copied: return "C"
        case .untracked: return "+"
        case .unmerged: return "!"
        }
    }

    var displayName: String {
        switch self {
        case .modified: return L10n.t("已修改", "Modified")
        case .added: return L10n.t("已新增", "Added")
        case .deleted: return L10n.t("已删除", "Deleted")
        case .renamed: return L10n.t("已重命名", "Renamed")
        case .copied: return L10n.t("已复制", "Copied")
        case .untracked: return L10n.t("新增（未跟踪）", "New (Untracked)")
        case .unmerged: return L10n.t("冲突", "Conflicted")
        }
    }

    static func fromCode(_ char: Character) -> GitChangeKind? {
        switch char {
        case "M", "T": return .modified
        case "A": return .added
        case "D": return .deleted
        case "R": return .renamed
        case "C": return .copied
        case "?": return .untracked
        case "U": return .unmerged
        default: return nil
        }
    }
}

struct GitFileChange: Identifiable, Hashable, Sendable {
    var id: String { "\(path)|\(indexKind?.rawValue ?? "-")|\(workTreeKind?.rawValue ?? "-")" }
    var path: String
    var oldPath: String?
    var indexKind: GitChangeKind?
    var workTreeKind: GitChangeKind?
    var isStaged: Bool
    var isUnstaged: Bool
    var isUntracked: Bool
    var isConflicted: Bool
    var conflictCode: String? = nil
    // Match the exact index version shown when confirming a changelist.
    var indexEntry: String? = nil

    var conflictKind: GitConflictKind? {
        guard isConflicted else { return nil }
        return GitConflictKind(code: conflictCode ?? "UU")
    }

    init(
        path: String,
        oldPath: String?,
        indexKind: GitChangeKind?,
        workTreeKind: GitChangeKind?,
        isStaged: Bool,
        isUnstaged: Bool,
        isUntracked: Bool,
        isConflicted: Bool,
        conflictCode: String? = nil
    ) {
        self.path = path
        self.oldPath = oldPath
        self.indexKind = indexKind
        self.workTreeKind = workTreeKind
        self.isStaged = isStaged
        self.isUnstaged = isUnstaged
        self.isUntracked = isUntracked
        self.isConflicted = isConflicted
        self.conflictCode = conflictCode
    }

    var fileName: String {
        (path as NSString).lastPathComponent
    }

    var directoryPath: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }

    func displayKind(forStaged staged: Bool) -> GitChangeKind {
        if isConflicted { return .unmerged }
        if isUntracked { return .untracked }
        if staged {
            return indexKind ?? .modified
        }
        return workTreeKind ?? .modified
    }
}

struct FileTreeNode: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var fullPath: String
    var isDirectory: Bool
    var change: GitFileChange?
    var children: [FileTreeNode]

    static func buildTree(from changes: [GitFileChange], staged: Bool) -> [FileTreeNode] {
        final class MutableNode {
            let name: String
            let fullPath: String
            var isDirectory: Bool
            var change: GitFileChange?
            var childMap: [String: MutableNode] = [:]

            init(name: String, fullPath: String, isDirectory: Bool, change: GitFileChange? = nil) {
                self.name = name
                self.fullPath = fullPath
                self.isDirectory = isDirectory
                self.change = change
            }

            func toValue() -> FileTreeNode {
                let sortedChildren = childMap.values
                    .sorted { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory {
                            return lhs.isDirectory && !rhs.isDirectory
                        }
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }
                    .map { $0.toValue() }
                return FileTreeNode(
                    id: "\(isDirectory ? "dir" : "file"):\(fullPath):\(change?.id ?? "")",
                    name: name,
                    fullPath: fullPath,
                    isDirectory: isDirectory,
                    change: change,
                    children: sortedChildren
                )
            }
        }

        let root = MutableNode(name: "", fullPath: "", isDirectory: true)
        for change in changes {
            let parts = change.path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            var current = root
            var runningPath = ""
            for (index, part) in parts.enumerated() {
                runningPath = runningPath.isEmpty ? part : "\(runningPath)/\(part)"
                let isLeaf = index == parts.count - 1
                if isLeaf {
                    current.childMap[part] = MutableNode(
                        name: part,
                        fullPath: runningPath,
                        isDirectory: false,
                        change: change
                    )
                } else {
                    if let existing = current.childMap[part] {
                        current = existing
                    } else {
                        let folder = MutableNode(name: part, fullPath: runningPath, isDirectory: true)
                        current.childMap[part] = folder
                        current = folder
                    }
                }
            }
        }
        return root.toValue().children
    }
}
