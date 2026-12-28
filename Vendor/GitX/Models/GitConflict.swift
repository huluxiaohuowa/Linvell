import Foundation

enum GitConflictKind: Equatable, Hashable, Sendable {
    case bothModified      // UU
    case bothAdded         // AA
    case bothDeleted       // DD
    case addedByUs         // AU
    case addedByThem       // UA
    case deletedByUs       // DU
    case deletedByThem     // UD
    case unknown(String)

    init(code: String) {
        switch code.uppercased() {
        case "UU": self = .bothModified
        case "AA": self = .bothAdded
        case "DD": self = .bothDeleted
        case "AU": self = .addedByUs
        case "UA": self = .addedByThem
        case "DU": self = .deletedByUs
        case "UD": self = .deletedByThem
        default: self = .unknown(code.uppercased())
        }
    }

    var code: String {
        switch self {
        case .bothModified: return "UU"
        case .bothAdded: return "AA"
        case .bothDeleted: return "DD"
        case .addedByUs: return "AU"
        case .addedByThem: return "UA"
        case .deletedByUs: return "DU"
        case .deletedByThem: return "UD"
        case .unknown(let raw): return raw
        }
    }

    var isDeleteModify: Bool {
        switch self {
        case .bothDeleted, .deletedByUs, .deletedByThem:
            return true
        default:
            return false
        }
    }

    var hasOursVersion: Bool {
        switch self {
        case .deletedByUs, .bothDeleted:
            return false
        default:
            return true
        }
    }

    var hasTheirsVersion: Bool {
        switch self {
        case .deletedByThem, .bothDeleted:
            return false
        default:
            return true
        }
    }

    func description(in lang: AppLanguage, isRebase: Bool) -> String {
        switch self {
        case .bothModified:
            return lang.t("双方都修改了此文件", "Both sides modified this file")
        case .bothAdded:
            return lang.t("双方都新增了此文件", "Both sides added this file")
        case .bothDeleted:
            return lang.t("双方都删除了此文件", "Both sides deleted this file")
        case .addedByUs:
            return isRebase
                ? lang.t("目标分支新增了此文件", "Added in target base")
                : lang.t("当前分支新增了此文件", "Added by current branch")
        case .addedByThem:
            return isRebase
                ? lang.t("你的提交新增了此文件", "Added by your commit")
                : lang.t("传入分支新增了此文件", "Added by incoming branch")
        case .deletedByUs:
            return isRebase
                ? lang.t("目标分支删除了此文件，而你的提交修改了它", "Deleted in target base, modified by your commit")
                : lang.t("当前分支删除了此文件，而传入分支修改了它", "Deleted by current branch, modified by incoming")
        case .deletedByThem:
            return isRebase
                ? lang.t("你的提交删除了此文件，而目标分支修改了它", "Deleted by your commit, modified in target base")
                : lang.t("传入分支删除了此文件，而当前分支修改了它", "Deleted by incoming branch, modified by current")
        case .unknown(let raw):
            return lang.t("未合并冲突 (\(raw))", "Unmerged conflict (\(raw))")
        }
    }
}

enum GitOperationKind: String, Equatable, Sendable {
    case merge
    case rebase
    case cherryPick
    case revert

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .merge: return lang.t("合并进行中 (Merge)", "Merge in Progress")
        case .rebase: return lang.t("变基进行中 (Rebase)", "Rebase in Progress")
        case .cherryPick: return lang.t("拣选进行中 (Cherry-pick)", "Cherry-pick in Progress")
        case .revert: return lang.t("回退进行中 (Revert)", "Revert in Progress")
        }
    }

    func continueTitle(in lang: AppLanguage) -> String {
        switch self {
        case .merge: return lang.t("完成合并", "Complete Merge")
        case .rebase: return lang.t("继续变基", "Continue Rebase")
        case .cherryPick: return lang.t("继续拣选", "Continue Cherry-pick")
        case .revert: return lang.t("继续回退", "Continue Revert")
        }
    }

    func abortTitle(in lang: AppLanguage) -> String {
        switch self {
        case .merge: return lang.t("中止合并", "Abort Merge")
        case .rebase: return lang.t("中止变基", "Abort Rebase")
        case .cherryPick: return lang.t("中止拣选", "Abort Cherry-pick")
        case .revert: return lang.t("中止回退", "Abort Revert")
        }
    }

    func skipTitle(in lang: AppLanguage) -> String {
        switch self {
        case .rebase: return lang.t("跳过此提交", "Skip Commit")
        case .cherryPick: return lang.t("跳过此提交", "Skip Commit")
        case .revert: return lang.t("跳过此提交", "Skip Commit")
        case .merge: return lang.t("跳过", "Skip")
        }
    }

    var icon: String {
        switch self {
        case .merge: return "arrow.triangle.merge"
        case .rebase: return "arrow.triangle.swap"
        case .cherryPick: return "arrow.turn.up.right"
        case .revert: return "arrow.uturn.backward.circle"
        }
    }
}

struct GitOperationInProgress: Equatable, Sendable {
    let kind: GitOperationKind
    let sourceLabel: String?
    let defaultCommitMessage: String?
    let isPausedForEdit: Bool

    init(
        kind: GitOperationKind,
        sourceLabel: String?,
        defaultCommitMessage: String?,
        isPausedForEdit: Bool = false
    ) {
        self.kind = kind
        self.sourceLabel = sourceLabel
        self.defaultCommitMessage = defaultCommitMessage
        self.isPausedForEdit = isPausedForEdit
    }

    var isRebase: Bool { kind == .rebase }

    func oursTitle(in lang: AppLanguage) -> String {
        isRebase
            ? lang.t("目标分支 (HEAD)", "Target Base (HEAD)")
            : lang.t("当前 (HEAD)", "Current (HEAD)")
    }

    func theirsTitle(in lang: AppLanguage) -> String {
        isRebase
            ? lang.t("你的提交", "Your Commit")
            : lang.t("传入分支", "Incoming")
    }
}

enum WholeFileConflictStrategy: Sendable {
    case ours
    case theirs
    case delete
}

enum ConflictResolutionChoice: Equatable, Sendable {
    case unresolved
    case ours
    case theirs
    case bothOursFirst
    case bothTheirsFirst
    case custom(String)
}

struct ConflictBlock: Identifiable, Equatable, Sendable {
    let id: Int
    let startLine: Int
    let endLine: Int
    let oursLabel: String
    let baseLabel: String?
    let theirsLabel: String
    let oursLines: [String]
    let baseLines: [String]?
    let theirsLines: [String]
    var choice: ConflictResolutionChoice = .unresolved

    var isResolved: Bool {
        if case .unresolved = choice { return false }
        return true
    }

    func resolvedLines() -> [String]? {
        switch choice {
        case .unresolved:
            return nil
        case .ours:
            return oursLines
        case .theirs:
            return theirsLines
        case .bothOursFirst:
            return oursLines + theirsLines
        case .bothTheirsFirst:
            return theirsLines + oursLines
        case .custom(let text):
            if text.isEmpty { return [] }
            let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            var lines = normalized.components(separatedBy: "\n")
            if lines.count > 1 && normalized.hasSuffix("\n") && lines.last == "" {
                lines.removeLast()
            }
            return lines
        }
    }

    func defaultEditText() -> String {
        if let lines = resolvedLines() {
            return lines.joined(separator: "\n")
        }
        return (oursLines + theirsLines).joined(separator: "\n")
    }
}

enum ConflictSegment: Identifiable, Equatable, Sendable {
    case context(id: String, startLine: Int, lines: [String])
    case conflict(ConflictBlock)

    var id: String {
        switch self {
        case .context(let id, _, _): return id
        case .conflict(let block): return "conflict-\(block.id)"
        }
    }
}

struct ParsedConflictFile: Equatable, Sendable {
    let path: String
    let lineEnding: String
    let hasTrailingNewline: Bool
    let isBinary: Bool
    let existsOnDisk: Bool
    var segments: [ConflictSegment]

    var blocks: [ConflictBlock] {
        segments.compactMap {
            if case let .conflict(block) = $0 { return block }
            return nil
        }
    }

    var totalConflictCount: Int { blocks.count }

    var resolvedConflictCount: Int {
        blocks.reduce(into: 0) { count, block in
            if block.isResolved { count += 1 }
        }
    }

    var allResolved: Bool {
        blocks.allSatisfy(\.isResolved)
    }

    var hasAnySelection: Bool {
        blocks.contains(where: \.isResolved)
    }
}

enum ConflictParser {
    private static func isMarkerLine(_ line: String, prefixChar: Character, minLength: Int = 7) -> Bool {
        var count = 0
        for ch in line {
            if ch == prefixChar {
                count += 1
            } else {
                return count >= minLength && ch == " "
            }
        }
        return count >= minLength
    }

    private static func markerLabel(_ line: String, prefixChar: Character) -> String {
        var index = line.startIndex
        while index < line.endIndex && line[index] == prefixChar {
            index = line.index(after: index)
        }
        return String(line[index...]).trimmingCharacters(in: .whitespaces)
    }

    static func containsConflictMarkers(_ text: String) -> Bool {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if isMarkerLine(line, prefixChar: "<")
                || isMarkerLine(line, prefixChar: "=")
                || isMarkerLine(line, prefixChar: ">") {
                return true
            }
        }
        return false
    }

    static func parse(text: String, path: String) -> ParsedConflictFile {
        let usesCRLF = text.contains("\r\n")
        let lineEnding = usesCRLF ? "\r\n" : "\n"
        let hasTrailingNewline = text.hasSuffix("\n") || text.hasSuffix("\r\n")
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")

        var rawLines = normalized.components(separatedBy: "\n")
        if hasTrailingNewline && rawLines.last == "" {
            rawLines.removeLast()
        }
        if text.isEmpty {
            return ParsedConflictFile(
                path: path,
                lineEnding: lineEnding,
                hasTrailingNewline: false,
                isBinary: false,
                existsOnDisk: true,
                segments: []
            )
        }

        enum ParseState {
            case context
            case ours
            case base
            case theirs
        }

        var segments: [ConflictSegment] = []
        var contextLines: [String] = []
        var contextStartLine = 1
        var contextCounter = 0
        var blockCounter = 0

        var state: ParseState = .context
        var blockStartLine = 1
        var oursLabel = ""
        var baseLabel: String?
        var theirsLabel = ""
        var oursLines: [String] = []
        var baseLines: [String]?
        var theirsLines: [String] = []
        var rawBlockLines: [String] = []

        func flushContext() {
            guard !contextLines.isEmpty else { return }
            contextCounter += 1
            segments.append(.context(
                id: "ctx-\(contextCounter)",
                startLine: contextStartLine,
                lines: contextLines
            ))
            contextLines = []
        }

        for (idx, line) in rawLines.enumerated() {
            let lineNumber = idx + 1
            switch state {
            case .context:
                if isMarkerLine(line, prefixChar: "<") {
                    flushContext()
                    state = .ours
                    blockStartLine = lineNumber
                    oursLabel = markerLabel(line, prefixChar: "<")
                    baseLabel = nil
                    theirsLabel = ""
                    oursLines = []
                    baseLines = nil
                    theirsLines = []
                    rawBlockLines = [line]
                } else {
                    if contextLines.isEmpty {
                        contextStartLine = lineNumber
                    }
                    contextLines.append(line)
                }

            case .ours:
                rawBlockLines.append(line)
                if isMarkerLine(line, prefixChar: "|") {
                    state = .base
                    baseLabel = markerLabel(line, prefixChar: "|")
                    baseLines = []
                } else if isMarkerLine(line, prefixChar: "=") && markerLabel(line, prefixChar: "=").isEmpty {
                    state = .theirs
                } else {
                    oursLines.append(line)
                }

            case .base:
                rawBlockLines.append(line)
                if isMarkerLine(line, prefixChar: "=") && markerLabel(line, prefixChar: "=").isEmpty {
                    state = .theirs
                } else {
                    baseLines?.append(line)
                }

            case .theirs:
                rawBlockLines.append(line)
                if isMarkerLine(line, prefixChar: ">") {
                    blockCounter += 1
                    theirsLabel = markerLabel(line, prefixChar: ">")
                    let block = ConflictBlock(
                        id: blockCounter,
                        startLine: blockStartLine,
                        endLine: lineNumber,
                        oursLabel: oursLabel.isEmpty ? "HEAD" : oursLabel,
                        baseLabel: baseLabel,
                        theirsLabel: theirsLabel.isEmpty ? "incoming" : theirsLabel,
                        oursLines: oursLines,
                        baseLines: baseLines,
                        theirsLines: theirsLines
                    )
                    segments.append(.conflict(block))
                    state = .context
                    contextStartLine = lineNumber + 1
                    rawBlockLines = []
                } else {
                    theirsLines.append(line)
                }
            }
        }

        // Unclosed conflict marker at EOF: preserve original lines safely as context.
        if state != .context && !rawBlockLines.isEmpty {
            if contextLines.isEmpty {
                contextStartLine = blockStartLine
            }
            contextLines.append(contentsOf: rawBlockLines)
        }
        flushContext()

        return ParsedConflictFile(
            path: path,
            lineEnding: lineEnding,
            hasTrailingNewline: hasTrailingNewline,
            isBinary: false,
            existsOnDisk: true,
            segments: segments
        )
    }

    static func render(file: ParsedConflictFile) -> String? {
        var outputLines: [String] = []
        for segment in file.segments {
            switch segment {
            case .context(_, _, let lines):
                outputLines.append(contentsOf: lines)
            case .conflict(let block):
                guard let resolved = block.resolvedLines() else {
                    return nil
                }
                outputLines.append(contentsOf: resolved)
            }
        }
        var joined = outputLines.joined(separator: file.lineEnding)
        if file.hasTrailingNewline && !joined.isEmpty {
            joined += file.lineEnding
        } else if file.hasTrailingNewline && joined.isEmpty {
            joined = file.lineEnding
        }
        return joined
    }

    static func loadFromDisk(repoPath: String, filePath: String) -> ParsedConflictFile {
        let fullURL = URL(fileURLWithPath: repoPath).appendingPathComponent(filePath)
        guard FileManager.default.fileExists(atPath: fullURL.path),
              let data = try? Data(contentsOf: fullURL) else {
            return ParsedConflictFile(
                path: filePath,
                lineEnding: "\n",
                hasTrailingNewline: true,
                isBinary: false,
                existsOnDisk: false,
                segments: []
            )
        }
        if data.prefix(4096).contains(0) {
            return ParsedConflictFile(
                path: filePath,
                lineEnding: "\n",
                hasTrailingNewline: false,
                isBinary: true,
                existsOnDisk: true,
                segments: []
            )
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return parse(text: text, path: filePath)
    }
}
