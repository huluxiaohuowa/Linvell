import Foundation

enum CompareEndpointKind: String, Hashable, Sendable {
    case localBranch
    case remoteBranch
    case tag
    case commit
    case stash
    case workingTree

    var icon: String {
        switch self {
        case .localBranch: return "arrow.triangle.branch"
        case .remoteBranch: return "cloud"
        case .tag: return "tag.fill"
        case .commit: return "circle.inset.filled"
        case .stash: return "archivebox.fill"
        case .workingTree: return "pencil.line"
        }
    }

    var tintHex: UInt32 {
        switch self {
        case .localBranch: return 0x10B981
        case .remoteBranch: return 0x8B5CF6
        case .tag: return 0xF59E0B
        case .commit: return 0x3B82F6
        case .stash: return 0x6366F1
        case .workingTree: return 0xF06A4E
        }
    }
}

struct CompareEndpoint: Identifiable, Hashable, Sendable {
    var id: String { kind == .workingTree ? "workingTree" : "\(kind.rawValue):\(ref)" }
    let kind: CompareEndpointKind
    let ref: String
    let displayName: String
    let subtitle: String?

    var isWorkingTree: Bool { kind == .workingTree }

    static func workingTree() -> CompareEndpoint {
        CompareEndpoint(
            kind: .workingTree,
            ref: "",
            displayName: L10n.t("当前工作区", "Working Tree"),
            subtitle: L10n.t("未提交的本地修改", "Uncommitted local changes")
        )
    }

    static func branch(_ branch: GitBranch) -> CompareEndpoint {
        CompareEndpoint(
            kind: branch.isRemote ? .remoteBranch : .localBranch,
            ref: branch.name,
            displayName: branch.name,
            subtitle: branch.lastCommitSubject.isEmpty ? branch.lastCommitHash : "\(branch.lastCommitHash) · \(branch.lastCommitSubject)"
        )
    }

    static func head(branchName: String) -> CompareEndpoint {
        let label = branchName.isEmpty ? "HEAD" : branchName
        return CompareEndpoint(
            kind: .localBranch,
            ref: branchName.isEmpty ? "HEAD" : branchName,
            displayName: label,
            subtitle: "HEAD"
        )
    }

    static func tag(_ tag: GitTag) -> CompareEndpoint {
        CompareEndpoint(
            kind: .tag,
            ref: tag.name,
            displayName: tag.name,
            subtitle: tag.message.isEmpty ? tag.targetHash : "\(tag.targetHash) · \(tag.message)"
        )
    }

    static func stash(_ stash: GitStash) -> CompareEndpoint {
        CompareEndpoint(
            kind: .stash,
            ref: stash.ref,
            displayName: stash.ref,
            subtitle: stash.message
        )
    }

    static func commit(_ commit: GitCommit) -> CompareEndpoint {
        CompareEndpoint(
            kind: .commit,
            ref: commit.hash,
            displayName: commit.shortHash,
            subtitle: commit.subject
        )
    }
}

enum CompareDiffMode: String, CaseIterable, Identifiable, Sendable {
    case twoDot
    case threeDot

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .twoDot: return lang.t("直接对比 (A..B)", "Direct (A..B)")
        case .threeDot: return lang.t("分支增量 (A...B)", "Changes (A...B)")
        }
    }

    func shortHelp(in lang: AppLanguage) -> String {
        switch self {
        case .twoDot:
            return lang.t(
                "比较 Base 与 Target 两个快照之间的最终代码差异（git diff A B）",
                "Compare final snapshots between Base and Target (git diff A B)"
            )
        case .threeDot:
            return lang.t(
                "仅查看 Target 相对于共同祖先的新增改动，类似 PR 视图（git diff A...B）",
                "Compare changes introduced on Target since its merge base with Base (git diff A...B)"
            )
        }
    }
}

struct CompareFileStat: Identifiable, Hashable, Sendable {
    var id: String { "\(status):\(oldPath ?? "")->\(path)" }
    let path: String
    let oldPath: String?
    let status: String
    let additions: Int
    let deletions: Int
    let isBinary: Bool

    var fileName: String {
        (path as NSString).lastPathComponent
    }

    var directoryPath: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir
    }
}

struct CompareSummary: Hashable, Sendable {
    let files: [CompareFileStat]
    let commitsAhead: [GitCommit]
    let commitsBehindCount: Int

    var totalAdditions: Int {
        files.reduce(0) { $0 + $1.additions }
    }

    var totalDeletions: Int {
        files.reduce(0) { $0 + $1.deletions }
    }
}

struct CompareRequest: Identifiable, Hashable, Sendable {
    let id = UUID()
    var base: CompareEndpoint
    var target: CompareEndpoint
    var mode: CompareDiffMode = .twoDot
}

struct FlatCompareTreeRow: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let fullPath: String
    let depth: Int
    let isDirectory: Bool
    let isCollapsed: Bool
    let fileCount: Int
    let stat: CompareFileStat?

    static func buildAndFlatten(
        files: [CompareFileStat],
        filterText: String = "",
        collapsedDirectories: Set<String> = []
    ) -> [FlatCompareTreeRow] {
        final class MutableNode {
            let name: String
            let fullPath: String
            let isDirectory: Bool
            var stat: CompareFileStat?
            var childMap: [String: MutableNode] = [:]
            var fileCount: Int = 0

            init(name: String, fullPath: String, isDirectory: Bool, stat: CompareFileStat? = nil) {
                self.name = name
                self.fullPath = fullPath
                self.isDirectory = isDirectory
                self.stat = stat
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

        let filtered = files.filter { file in
            if !isFiltering { return true }
            if file.path.lowercased().contains(lowerQuery) { return true }
            if let old = file.oldPath, old.lowercased().contains(lowerQuery) { return true }
            return false
        }

        let root = MutableNode(name: "", fullPath: "", isDirectory: true)
        for file in filtered {
            let parts = file.path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            var current = root
            var runningPath = ""
            for (index, part) in parts.enumerated() {
                runningPath = runningPath.isEmpty ? part : "\(runningPath)/\(part)"
                let isLeaf = index == parts.count - 1
                if isLeaf {
                    let leaf = MutableNode(name: part, fullPath: runningPath, isDirectory: false, stat: file)
                    leaf.fileCount = 1
                    current.childMap[part] = leaf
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

        var rows: [FlatCompareTreeRow] = []
        rows.reserveCapacity(filtered.count + 16)

        func walk(_ node: MutableNode, depth: Int) {
            for child in node.sortedChildren() {
                let isCollapsed = child.isDirectory && !isFiltering && collapsedDirectories.contains(child.fullPath)
                rows.append(FlatCompareTreeRow(
                    id: "\(child.isDirectory ? "dir" : "file"):\(child.fullPath)",
                    name: child.name,
                    fullPath: child.fullPath,
                    depth: depth,
                    isDirectory: child.isDirectory,
                    isCollapsed: isCollapsed,
                    fileCount: child.fileCount,
                    stat: child.stat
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
