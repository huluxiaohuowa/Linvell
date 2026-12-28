import Foundation

struct FileHistoryEntry: Identifiable, Hashable, Sendable {
    var id: String { "\(commit.hash):\(filePath)" }
    let commit: GitCommit
    let filePath: String
    let previousPath: String?
    let changeStatus: String

    var fileName: String {
        (filePath as NSString).lastPathComponent
    }
}

struct GitBlameLine: Identifiable, Hashable, Sendable {
    var id: Int { finalLineNumber }
    let commitHash: String
    let shortHash: String
    let isUncommitted: Bool
    let originalLineNumber: Int
    let finalLineNumber: Int
    let authorName: String
    let authorEmail: String
    let authorDate: Date
    let summary: String
    let previousCommitHash: String?
    let previousFilePath: String?
    let filePathAtCommit: String
    let content: String
    let isBlockStart: Bool
    let ageRank: Double
}

struct GitTreeEntry: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let mode: String
    let objectType: String
    let objectHash: String
    let size: Int64?

    var fileName: String {
        (path as NSString).lastPathComponent
    }

    var directoryPath: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }

    var formattedSize: String {
        guard let size else { return "" }
        if size < 1024 {
            return "\(size) B"
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct HistoricalFileTreeNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let entry: GitTreeEntry?
    let fileCount: Int
    let children: [HistoricalFileTreeNode]
}

struct FlatHistoricalTreeRow: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let fullPath: String
    let depth: Int
    let isDirectory: Bool
    let isCollapsed: Bool
    let fileCount: Int
    let entry: GitTreeEntry?

    static func buildAndFlatten(
        entries: [GitTreeEntry],
        filterText: String = "",
        collapsedDirectories: Set<String> = []
    ) -> [FlatHistoricalTreeRow] {
        final class MutableNode {
            let name: String
            let fullPath: String
            let isDirectory: Bool
            var entry: GitTreeEntry?
            var childMap: [String: MutableNode] = [:]
            var fileCount: Int = 0

            init(name: String, fullPath: String, isDirectory: Bool, entry: GitTreeEntry? = nil) {
                self.name = name
                self.fullPath = fullPath
                self.isDirectory = isDirectory
                self.entry = entry
            }

            func sortedChildren() -> [MutableNode] {
                childMap.values.sorted { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory {
                        return lhs.isDirectory && !rhs.isDirectory
                    }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }
        }

        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFiltering = !trimmed.isEmpty
        let lowerQuery = trimmed.lowercased()

        let filtered = entries.filter { entry in
            guard entry.objectType == "blob" || entry.objectType.isEmpty else { return false }
            if !isFiltering { return true }
            return entry.path.lowercased().contains(lowerQuery)
        }

        let root = MutableNode(name: "", fullPath: "", isDirectory: true)
        for entry in filtered {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            var current = root
            var runningPath = ""
            for (index, part) in parts.enumerated() {
                runningPath = runningPath.isEmpty ? part : "\(runningPath)/\(part)"
                let isLeaf = index == parts.count - 1
                if isLeaf {
                    let leaf = MutableNode(
                        name: part,
                        fullPath: runningPath,
                        isDirectory: false,
                        entry: entry
                    )
                    leaf.fileCount = 1
                    current.childMap[part] = leaf
                } else {
                    if let existing = current.childMap[part] {
                        current = existing
                    } else {
                        let folder = MutableNode(
                            name: part,
                            fullPath: runningPath,
                            isDirectory: true
                        )
                        current.childMap[part] = folder
                        current = folder
                    }
                }
            }
        }

        func computeCounts(_ node: MutableNode) -> Int {
            if !node.isDirectory {
                node.fileCount = 1
                return 1
            }
            var total = 0
            for child in node.childMap.values {
                total += computeCounts(child)
            }
            node.fileCount = total
            return total
        }
        _ = computeCounts(root)

        var rows: [FlatHistoricalTreeRow] = []
        rows.reserveCapacity(filtered.count + 16)

        func walk(_ node: MutableNode, depth: Int) {
            for child in node.sortedChildren() {
                let isCollapsed = child.isDirectory && !isFiltering && collapsedDirectories.contains(child.fullPath)
                rows.append(FlatHistoricalTreeRow(
                    id: "\(child.isDirectory ? "dir" : "file"):\(child.fullPath)",
                    name: child.name,
                    fullPath: child.fullPath,
                    depth: depth,
                    isDirectory: child.isDirectory,
                    isCollapsed: isCollapsed,
                    fileCount: child.fileCount,
                    entry: child.entry
                ))
                if child.isDirectory && !isCollapsed {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        return rows
    }
}

struct HistoricalFileContent: Hashable, Sendable {
    let commitHash: String
    let filePath: String
    let isBinary: Bool
    let isTruncated: Bool
    let byteSize: Int
    let text: String
    let lines: [String]
}

enum CommitDetailFilesTab: String, CaseIterable, Identifiable, Sendable {
    case changedFiles
    case fullTree

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .changedFiles: return lang.t("本次变更", "Changed")
        case .fullTree: return lang.t("完整文件树", "File Tree")
        }
    }
}

enum HistoricalFilePreviewMode: String, CaseIterable, Identifiable, Sendable {
    case source
    case diffWithWorkingTree

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .source: return lang.t("源码", "Source")
        case .diffWithWorkingTree: return lang.t("与当前对比", "Diff vs Working")
        }
    }
}

enum FileInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case history
    case blame

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .history: return lang.t("文件历史", "File History")
        case .blame: return lang.t("逐行追溯", "Blame")
        }
    }
}

struct FileInspectorRequest: Identifiable, Hashable, Sendable {
    let id = UUID()
    let mode: FileInspectorTab
    let filePath: String
    var initialRevision: String? = nil
}
