import Foundation

struct GitBranch: Identifiable, Hashable, Sendable {
    var id: String { "\(isRemote ? "remote" : "local"):\(name)" }
    let name: String
    let shortName: String
    let fullRef: String
    let isRemote: Bool
    let isCurrent: Bool
    let upstream: String?
    let upstreamRef: String?
    let remoteName: String?

    var localName: String {
        String(fullRef.dropFirst("refs/heads/".count))
    }

    var remoteBranchName: String {
        guard let remoteName else { return "" }
        return String(fullRef.dropFirst("refs/remotes/\(remoteName)/".count))
    }

    let ahead: Int
    let behind: Int
    let lastCommitHash: String
    let lastCommitSubject: String
    let lastCommitDate: Date?
}

enum BranchCreationSource {
    case current
    case commit(String)
    case remote(GitBranch)

    var suggestedName: String {
        guard case .remote(let branch) = self else { return "" }
        return branch.remoteBranchName
    }
}

struct GitTag: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let targetHash: String
    let message: String
    let date: Date?
}

struct GitStash: Identifiable, Hashable, Sendable {
    var id: String { ref }
    let index: Int
    let ref: String
    let message: String
    let date: Date?
}

struct GitRemote: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let fetchURL: String
    let pushURL: String
}

/// Compare fully qualified upstream refs. A matching local name alone is not a tracking relationship.
enum RemoteBranchRoute: Equatable {
    case create
    case choose
    case current
    case openWorktree(GitWorktree)
    case switchLocal(GitBranch)

    static func resolve(_ remote: GitBranch, locals: [GitBranch], worktrees: [String: GitWorktree]) -> Self {
        let matches = locals.filter { $0.upstreamRef == remote.fullRef }
        if matches.count > 1 { return .choose }
        let collision = locals.contains { $0.localName == remote.remoteBranchName && $0.upstreamRef != remote.fullRef }
        if collision { return .choose }
        guard let local = matches.first else { return .create }
        if local.isCurrent { return .current }
        if let tree = worktrees[local.localName] { return .openWorktree(tree) }
        return .switchLocal(local)
    }
}
