import Foundation

enum WorktreeBranchMode: Equatable, Sendable {
    /// git worktree add -b <newBranch> <path> [startPoint]
    case newBranch(name: String, startPoint: String?)
    /// git worktree add <path> <branch>  (or --track -b <local> <path> <remote>)
    case existingBranch(name: String, isRemote: Bool)
    /// git worktree add --detach <path> <commitOrRef>
    case detachedHead(startPoint: String)
}

struct GitWorktree: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let headHash: String
    let branch: String?
    let isMain: Bool
    let isCurrent: Bool
    let isDetached: Bool
    let isBare: Bool
    let isLocked: Bool
    let lockReason: String?
    let isPrunable: Bool
    let prunableReason: String?

    // Async enriched fields (optional so first paint never blocks)
    var dirtyCount: Int? = nil
    var aheadCount: Int = 0
    var behindCount: Int = 0
    var existsOnDisk: Bool = true

    var shortHash: String { String(headHash.prefix(7)) }
    var directoryName: String { (path as NSString).lastPathComponent }

    var abbreviatedPath: String {
        if SSHGitRoute.matches(path) { return SSHGitRoute.display(path) }
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    var displayTitle: String {
        if isBare {
            return L10n.t("Bare 仓库", "Bare Repository")
        }
        if let branch, !branch.isEmpty {
            return branch
        }
        if isDetached {
            return shortHash.isEmpty ? "HEAD" : "HEAD (\(shortHash))"
        }
        return directoryName
    }
}

enum WorktreePathHelper {
    /// Canonical path resolving symlinks (e.g. `/var` -> `/private/var`, `/tmp` -> `/private/tmp`)
    /// and removing trailing slashes (except root `/`).
    static func canonicalPath(_ raw: String) -> String {
        if SSHGitRoute.matches(raw) { return raw }
        var result = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
        while result.hasSuffix("/") && result.count > 1 {
            result.removeLast()
        }
        return result
    }

    /// Sanitizes a branch name or label into a safe directory slug.
    static func sanitizedBranchSlug(_ branchName: String) -> String {
        let invalidSet = CharacterSet(charactersIn: "/:\\*?\"<>|")
            .union(.whitespacesAndNewlines)
            .union(.controlCharacters)
        let scalars = branchName.unicodeScalars.map { scalar -> Character in
            invalidSet.contains(scalar) ? "-" : Character(scalar)
        }
        var result = ""
        var previousWasDash = false
        for ch in scalars {
            if ch == "-" {
                if !previousWasDash {
                    result.append("-")
                    previousWasDash = true
                }
            } else {
                result.append(ch)
                previousWasDash = false
            }
        }
        let trimSet = CharacterSet(charactersIn: "-.")
        return result.trimmingCharacters(in: trimSet)
    }

    /// Computes `<parentOfMain>/<mainDirName>-<slug>` as the default worktree location.
    static func suggestedPath(mainRepoPath: String, branchOrLabel: String) -> String {
        let mainURL = URL(fileURLWithPath: mainRepoPath).standardizedFileURL
        let parentURL = mainURL.deletingLastPathComponent()
        let mainDirName = mainURL.lastPathComponent
        let slug = sanitizedBranchSlug(branchOrLabel)
        let folderName = slug.isEmpty ? "\(mainDirName)-worktree" : "\(mainDirName)-\(slug)"
        return parentURL.appendingPathComponent(folderName).standardizedFileURL.path
    }
}
