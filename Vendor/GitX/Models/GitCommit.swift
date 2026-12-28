import Foundation

enum GitRefKind: String, Hashable, Sendable {
    case head
    case localBranch
    case remoteBranch
    case tag
}

struct GitRef: Identifiable, Hashable, Sendable {
    var id: String { "\(kind.rawValue):\(name)" }
    let kind: GitRefKind
    let name: String
}

struct GitCommit: Identifiable, Hashable, Sendable {
    var id: String { hash }
    let hash: String
    let shortHash: String
    let parents: [String]
    let authorName: String
    let authorEmail: String
    let authorDate: Date
    let subject: String
    let body: String
    let refs: [GitRef]

    var isMerge: Bool { parents.count > 1 }
}

struct CommitFileStat: Identifiable, Hashable, Sendable {
    var id: String { "\(status):\(path)" }
    let path: String
    let oldPath: String?
    let status: String
    let additions: Int
    let deletions: Int

    var fileName: String {
        (path as NSString).lastPathComponent
    }
}
