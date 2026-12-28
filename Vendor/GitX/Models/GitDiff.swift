import Foundation

enum DiffLineKind: String, Hashable, Sendable {
    case context
    case addition
    case deletion
    case meta
}

struct DiffLine: Identifiable, Hashable, Sendable {
    let id: Int
    let kind: DiffLineKind
    let oldLineNumber: Int?
    let newLineNumber: Int?
    let content: String
    /// Character offset ranges inside `content` that changed relative to the paired line.
    var highlightRanges: [Range<Int>]

    init(
        id: Int,
        kind: DiffLineKind,
        oldLineNumber: Int?,
        newLineNumber: Int?,
        content: String,
        highlightRanges: [Range<Int>] = []
    ) {
        self.id = id
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.content = content
        self.highlightRanges = highlightRanges
    }
}

struct DiffHunk: Identifiable, Hashable, Sendable {
    let id: Int
    let header: String
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int
    let lines: [DiffLine]
}

struct DiffFile: Identifiable, Hashable, Sendable {
    var id: String { "\(oldPath ?? "")->\(newPath)" }
    let oldPath: String?
    let newPath: String
    let isBinary: Bool
    let isTruncated: Bool
    let hunks: [DiffHunk]
    let rawText: String

    var additionsCount: Int {
        hunks.reduce(0) { total, hunk in
            total + hunk.lines.reduce(0) { $0 + ($1.kind == .addition ? 1 : 0) }
        }
    }

    var deletionsCount: Int {
        hunks.reduce(0) { total, hunk in
            total + hunk.lines.reduce(0) { $0 + ($1.kind == .deletion ? 1 : 0) }
        }
    }
}

struct SideBySideDiffRow: Identifiable, Hashable, Sendable {
    let id: Int
    let left: DiffLine?
    let right: DiffLine?

    var selectableChangeLineIDs: [Int] {
        var ids: [Int] = []
        if let left, left.kind == .deletion {
            ids.append(left.id)
        }
        if let right, right.kind == .addition {
            ids.append(right.id)
        }
        return ids
    }

    var isChangeRow: Bool {
        !selectableChangeLineIDs.isEmpty
    }
}

enum DiffLinePatchAction: Equatable, Sendable {
    case stage
    case unstage
    case discard
}
