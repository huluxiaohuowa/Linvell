import Foundation
import LinvellCore

struct ParsedPorcelainStatus: Equatable, Sendable {
    var branch: String = "HEAD"
    var headOID: String?
    var isDetachedHead: Bool = false
    var upstream: String? = nil
    var ahead: Int = 0
    var behind: Int = 0
    var changes: [GitFileChange] = []
}

enum GitService {
    // MARK: - Pure Parsers (Unit-Testable)

    static func parsePorcelainV2Status(_ raw: String) -> ParsedPorcelainStatus {
        var result = ParsedPorcelainStatus()
        let records = raw.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        var i = 0

        while i < records.count {
            let record = records[i]
            if record.hasPrefix("# branch.oid ") {
                let oid = String(record.dropFirst("# branch.oid ".count))
                result.headOID = oid == "(initial)" ? nil : oid
            } else if record.hasPrefix("# branch.head ") {
                let head = String(record.dropFirst("# branch.head ".count))
                if head == "(detached)" {
                    result.branch = L10n.t("HEAD (游离)", "HEAD (Detached)")
                    result.isDetachedHead = true
                } else {
                    result.branch = head
                    result.isDetachedHead = false
                }
            } else if record.hasPrefix("# branch.upstream ") {
                result.upstream = String(record.dropFirst("# branch.upstream ".count))
            } else if record.hasPrefix("# branch.ab ") {
                let parts = String(record.dropFirst("# branch.ab ".count)).split(separator: " ")
                for part in parts {
                    if part.hasPrefix("+"), let val = Int(part.dropFirst()) {
                        result.ahead = val
                    } else if part.hasPrefix("-"), let val = Int(part.dropFirst()) {
                        result.behind = val
                    }
                }
            } else if record.hasPrefix("1 ") {
                // Ordinary changed entry: 1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>
                let parts = record.split(separator: " ", maxSplits: 8).map(String.init)
                if parts.count == 9 {
                    let xy = Array(parts[1])
                    let indexKind = xy.count > 0 ? GitChangeKind.fromCode(xy[0]) : nil
                    let workKind = xy.count > 1 ? GitChangeKind.fromCode(xy[1]) : nil
                    var change = GitFileChange(
                        path: parts[8],
                        oldPath: nil,
                        indexKind: indexKind,
                        workTreeKind: workKind,
                        isStaged: indexKind != nil,
                        isUnstaged: workKind != nil,
                        isUntracked: false,
                        isConflicted: false
                    )
                    change.indexEntry = "\(parts[4]):\(parts[7])"
                    result.changes.append(change)
                }
            } else if record.hasPrefix("2 ") {
                // Renamed/copied entry: 2 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>\0<origPath>
                let parts = record.split(separator: " ", maxSplits: 9).map(String.init)
                if parts.count == 10 {
                    let xy = Array(parts[1])
                    let indexKind = xy.count > 0 ? GitChangeKind.fromCode(xy[0]) : nil
                    let workKind = xy.count > 1 ? GitChangeKind.fromCode(xy[1]) : nil
                    let origPath = (i + 1 < records.count) ? records[i + 1] : nil
                    if origPath != nil { i += 1 }
                    var change = GitFileChange(
                        path: parts[9],
                        oldPath: origPath,
                        indexKind: indexKind,
                        workTreeKind: workKind,
                        isStaged: indexKind != nil,
                        isUnstaged: workKind != nil,
                        isUntracked: false,
                        isConflicted: false
                    )
                    change.indexEntry = "\(parts[4]):\(parts[7])"
                    result.changes.append(change)
                }
            } else if record.hasPrefix("u ") {
                // Unmerged entry: u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>
                let parts = record.split(separator: " ", maxSplits: 10).map(String.init)
                if parts.count == 11 {
                    result.changes.append(GitFileChange(
                        path: parts[10],
                        oldPath: nil,
                        indexKind: .unmerged,
                        workTreeKind: .unmerged,
                        isStaged: false,
                        isUnstaged: true,
                        isUntracked: false,
                        isConflicted: true,
                        conflictCode: parts[1]
                    ))
                }
            } else if record.hasPrefix("? ") {
                let path = String(record.dropFirst(2))
                result.changes.append(GitFileChange(
                    path: path,
                    oldPath: nil,
                    indexKind: nil,
                    workTreeKind: .untracked,
                    isStaged: false,
                    isUnstaged: true,
                    isUntracked: true,
                    isConflicted: false
                ))
            }
            i += 1
        }
        return result
    }

    static func parseRefs(_ raw: String, currentBranch: String?) -> [GitRef] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var refs: [GitRef] = []
        for token in trimmed.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if token == "HEAD" {
                refs.append(GitRef(kind: .head, name: "HEAD"))
            } else if token.hasPrefix("HEAD -> ") {
                var target = String(token.dropFirst("HEAD -> ".count))
                if target.hasPrefix("refs/heads/") {
                    target = String(target.dropFirst("refs/heads/".count))
                }
                refs.append(GitRef(kind: .head, name: target))
            } else if token.hasPrefix("tag: ") {
                var tagName = String(token.dropFirst("tag: ".count))
                if tagName.hasPrefix("refs/tags/") {
                    tagName = String(tagName.dropFirst("refs/tags/".count))
                }
                refs.append(GitRef(kind: .tag, name: tagName))
            } else if token.hasPrefix("refs/heads/") {
                let name = String(token.dropFirst("refs/heads/".count))
                if !name.isEmpty {
                    refs.append(GitRef(kind: .localBranch, name: name))
                }
            } else if token.hasPrefix("refs/remotes/") {
                let name = String(token.dropFirst("refs/remotes/".count))
                if !name.isEmpty {
                    refs.append(GitRef(kind: .remoteBranch, name: name))
                }
            } else if token.hasPrefix("refs/tags/") {
                let name = String(token.dropFirst("refs/tags/".count))
                if !name.isEmpty {
                    refs.append(GitRef(kind: .tag, name: name))
                }
            } else if token.hasPrefix("refs/stash") {
                continue
            } else if token.contains("/") {
                refs.append(GitRef(kind: .remoteBranch, name: token))
            } else if !token.isEmpty {
                refs.append(GitRef(kind: .localBranch, name: token))
            }
        }
        return refs
    }

    static func convertRemoteToWebURL(_ rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var normalized = trimmed
        if normalized.hasPrefix("git@") {
            let withoutPrefix = String(normalized.dropFirst(4))
            normalized = "https://" + withoutPrefix.replacingOccurrences(of: ":", with: "/", options: [], range: withoutPrefix.range(of: ":"))
        } else if normalized.hasPrefix("ssh://git@") {
            normalized = "https://" + String(normalized.dropFirst("ssh://git@".count))
        }
        if normalized.hasSuffix(".git") {
            normalized = String(normalized.dropLast(4))
        }
        return URL(string: normalized)
    }

    // MARK: - Repository Detection & Summary

    static func isGitRepository(at path: String) -> Bool {
        if SSHGitRoute.matches(path) { return SSHGitRoute.route(path) != nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let gitPath = (path as NSString).appendingPathComponent(".git")
        return FileManager.default.fileExists(atPath: gitPath)
    }

    /// Resolves the actual `.git` directory path, including Git worktrees and submodules where `.git` is a pointer file.
    static func resolveGitDirectory(at path: String) -> String? {
        if SSHGitRoute.matches(path) { return nil }
        let gitPath = (path as NSString).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: gitPath, isDirectory: &isDir) else {
            return nil
        }
        if isDir.boolValue {
            return URL(fileURLWithPath: gitPath).standardizedFileURL.path
        }
        guard let content = try? String(contentsOfFile: gitPath, encoding: .utf8) else {
            return nil
        }
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.lowercased().hasPrefix("gitdir:") else { continue }
            let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            if target.hasPrefix("/") {
                return URL(fileURLWithPath: target).standardizedFileURL.path
            }
            return URL(fileURLWithPath: path).appendingPathComponent(target).standardizedFileURL.path
        }
        return nil
    }

    /// Resolves the shared Git common directory (`commondir` for linked worktrees, otherwise `.git`).
    static func resolveGitCommonDirectory(at path: String) -> String? {
        guard let gitDir = resolveGitDirectory(at: path) else {
            return nil
        }
        let commonDirFile = (gitDir as NSString).appendingPathComponent("commondir")
        guard FileManager.default.fileExists(atPath: commonDirFile),
              let content = try? String(contentsOfFile: commonDirFile, encoding: .utf8) else {
            return WorktreePathHelper.canonicalPath(gitDir)
        }
        let raw = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return WorktreePathHelper.canonicalPath(gitDir)
        }
        if raw.hasPrefix("/") {
            return WorktreePathHelper.canonicalPath(raw)
        }
        let resolved = URL(fileURLWithPath: gitDir).appendingPathComponent(raw).path
        return WorktreePathHelper.canonicalPath(resolved)
    }

    /// Returns a lightweight fingerprint covering HEAD, branches, remotes, tags, and stashes.
    static func refsFingerprint(at path: String, currentBranch: String) async -> String {
        guard let result = try? await GitRunner.shared.run(
            args: ["show-ref", "--head"],
            in: path,
            allowFailure: true
        ) else {
            return currentBranch
        }
        return "\(currentBranch)\n\(result.stdout)"
    }

    /// Runs a single `git status --porcelain=v2 --branch -z` together with `log -1` and `remote get-url origin`.
    static func workspaceSnapshot(at path: String, expandUntracked: Bool = true) async -> (summary: RepositoryStatusSummary, changes: [GitFileChange]) {
        guard isGitRepository(at: path) else {
            return (.missing, [])
        }
        do {
            async let statusResult = GitRunner.shared.run(
                args: ["status", "--porcelain=v2", "--branch", "-z"] + (expandUntracked ? ["-uall"] : []),
                in: path,
                allowFailure: true
            )
            async let lastCommitResult = GitRunner.shared.run(
                args: ["log", "-1", "--format=%H%x1f%ct%x1f%s"],
                in: path,
                allowFailure: true
            )
            async let remoteResult = GitRunner.shared.run(
                args: ["remote", "get-url", "origin"],
                in: path,
                allowFailure: true
            )

            let status = try await statusResult
            let lastCommit = try await lastCommitResult
            let remote = try await remoteResult

            if !status.succeeded && SSHGitRoute.matches(path) { return (.missing,[]) }
            let parsed = status.succeeded ? parsePorcelainV2Status(status.stdout) : ParsedPorcelainStatus()
            var staged = 0
            var unstaged = 0
            var untracked = 0
            var conflicted = 0
            for change in parsed.changes {
                if change.isConflicted {
                    conflicted += 1
                } else if change.isUntracked {
                    untracked += 1
                } else {
                    if change.isStaged { staged += 1 }
                    if change.isUnstaged { unstaged += 1 }
                }
            }

            var lastHash: String?
            var lastDate: Date?
            var lastSubject: String?
            if lastCommit.succeeded {
                let text = lastCommit.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                let pieces = text.split(separator: "\u{1f}", maxSplits: 2).map(String.init)
                if let hash = pieces.first, !hash.isEmpty {
                    lastHash = hash
                }
                if pieces.count > 1, let ts = TimeInterval(pieces[1]) {
                    lastDate = Date(timeIntervalSince1970: ts)
                }
                if pieces.count > 2 {
                    lastSubject = pieces[2]
                }
            }

            let remoteURL = remote.succeeded ? remote.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil

            let summary = RepositoryStatusSummary(
                currentBranch: parsed.branch,
                upstream: parsed.upstream,
                stagedCount: staged,
                unstagedCount: unstaged,
                untrackedCount: untracked,
                conflictedCount: conflicted,
                aheadCount: parsed.ahead,
                behindCount: parsed.behind,
                isMissing: false,
                isDetachedHead: parsed.isDetachedHead,
                lastCommitHash: status.succeeded ? parsed.headOID : lastHash,
                lastCommitSubject: lastSubject,
                lastCommitDate: lastDate,
                remoteURL: (remoteURL?.isEmpty == false) ? remoteURL : nil
            )
            return (summary, parsed.changes)
        } catch {
            return (.missing, [])
        }
    }

    static func statusSummary(at path: String) async -> RepositoryStatusSummary {
        await workspaceSnapshot(at: path, expandUntracked: false).summary
    }

    static func workingChanges(at path: String) async throws -> ParsedPorcelainStatus {
        let result = try await GitRunner.shared.run(
            args: ["status", "--porcelain=v2", "--branch", "-z", "-uall"],
            in: path
        )
        return parsePorcelainV2Status(result.stdout)
    }

    // MARK: - Diff & Staging

    static func diff(at path: String, file: GitFileChange, staged: Bool) async throws -> [DiffFile] {
        if file.isUntracked && !staged {
            return await Task.detached(priority: .userInitiated) {
                diffUntracked(at: path, filePath: file.path)
            }.value
        }
        var args = ["diff", "--no-color", "--unified=3"]
        if staged {
            args.append("--cached")
        }
        args.append("--")
        args.append(file.path)
        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            DiffParser.parse(diffText: raw)
        }.value
    }

    static func diffUntracked(at path: String, filePath: String) -> [DiffFile] {
        let fullURL = URL(fileURLWithPath: path).appendingPathComponent(filePath)
        let maxBytes = 512 * 1024
        guard let preview = try? SSHGitRoute.fileData(fullURL,root:path,limit:maxBytes+1) else { return [] }
        let fileSize = preview.count
        let data = preview.prefix(maxBytes)
        if data.prefix(4096).contains(0) {
            return [DiffFile(
                oldPath: nil,
                newPath: filePath,
                isBinary: true,
                isTruncated: false,
                hunks: [],
                rawText: ""
            )]
        }

        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var rawLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if rawLines.last == "" { rawLines.removeLast() }
        let maxLines = 4000
        let truncatedByBytes = fileSize > maxBytes
        let truncated = truncatedByBytes || rawLines.count > maxLines
        let slice = rawLines.count > maxLines ? Array(rawLines.prefix(maxLines)) : rawLines

        let diffLines = slice.enumerated().map { idx, content in
            DiffLine(id: idx + 1, kind: .addition, oldLineNumber: nil, newLineNumber: idx + 1, content: content)
        }
        let hunk = DiffHunk(
            id: 1,
            header: "@@ -0,0 +1,\(diffLines.count) @@",
            oldStart: 0,
            oldCount: 0,
            newStart: 1,
            newCount: diffLines.count,
            lines: diffLines
        )
        return [DiffFile(
            oldPath: nil,
            newPath: filePath,
            isBinary: false,
            isTruncated: truncated,
            hunks: [hunk],
            rawText: ""
        )]
    }

    static func stagedDiffRaw(at path: String, maxChars: Int = 12_000) async throws -> String {
        let result = try await GitRunner.shared.run(args: ["diff", "--cached", "--no-color"], in: path)
        if result.stdout.count > maxChars {
            return String(result.stdout.prefix(maxChars)) + L10n.t("\n... (diff 已截断)", "\n... (diff truncated)")
        }
        return result.stdout
    }

    static func hasHeadCommit(at path: String) async -> Bool {
        guard let result = try? await GitRunner.shared.run(
            args: ["rev-parse", "--verify", "HEAD"],
            in: path,
            allowFailure: true
        ) else {
            return false
        }
        return result.succeeded
    }

    static func diffAgainstHead(at path: String, file: GitFileChange) async throws -> [DiffFile] {
        if file.isUntracked {
            return await Task.detached(priority: .userInitiated) {
                diffUntracked(at: path, filePath: file.path)
            }.value
        }

        let hasHead = await hasHeadCommit(at: path)
        if hasHead {
            let result = try await GitRunner.shared.run(
                args: ["diff", "HEAD", "--no-color", "--unified=3", "--", file.path],
                in: path,
                allowFailure: true
            )
            let raw = result.stdout
            if !raw.isEmpty {
                return await Task.detached(priority: .userInitiated) {
                    DiffParser.parse(diffText: raw)
                }.value
            }
            return []
        }

        // Unborn branch (no HEAD yet): prefer cached diff, otherwise preview file content as added.
        let cachedResult = try await GitRunner.shared.run(
            args: ["diff", "--cached", "--no-color", "--unified=3", "--", file.path],
            in: path,
            allowFailure: true
        )
        let cachedRaw = cachedResult.stdout
        if !cachedRaw.isEmpty {
            return await Task.detached(priority: .userInitiated) {
                DiffParser.parse(diffText: cachedRaw)
            }.value
        }
        return await Task.detached(priority: .userInitiated) {
            diffUntracked(at: path, filePath: file.path)
        }.value
    }

    static func diffRawForFiles(at path: String, files: [GitFileChange], maxChars: Int = 12_000) async throws -> String {
        guard !files.isEmpty else { return "" }
        let trackedPaths = files.filter { !$0.isUntracked }.map(\.path)
        let untrackedFiles = files.filter(\.isUntracked)

        var chunks: [String] = []
        if !trackedPaths.isEmpty {
            let hasHead = await hasHeadCommit(at: path)
            var args = ["diff"]
            args.append(hasHead ? "HEAD" : "--cached")
            args.append(contentsOf: ["--no-color", "--"])
            args.append(contentsOf: trackedPaths)
            let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
            let text = result.stdout.trimmingCharacters(in: .newlines)
            if !text.isEmpty {
                chunks.append(text)
            }
        }

        if !untrackedFiles.isEmpty {
            let perFileLimit = max(1_000, maxChars / max(1, files.count))
            let untrackedText = await Task.detached(priority: .userInitiated) { () -> String in
                var sections: [String] = []
                for file in untrackedFiles {
                    let fullURL = URL(fileURLWithPath: path).appendingPathComponent(file.path)
                    guard let data = try? SSHGitRoute.fileData(fullURL,root:path,limit:min(64 * 1024, perFileLimit * 4)) else { continue }
                    if data.prefix(4096).contains(0) { continue }
                    let content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                    var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    if lines.last == "" { lines.removeLast() }
                    let addedLines = lines.map { "+\($0)" }.joined(separator: "\n")
                    let header = "diff --git a/\(file.path) b/\(file.path)\nnew file mode 100644\n--- /dev/null\n+++ b/\(file.path)\n@@ -0,0 +1,\(lines.count) @@\n"
                    sections.append(header + addedLines)
                }
                return sections.joined(separator: "\n")
            }.value
            if !untrackedText.isEmpty {
                chunks.append(untrackedText)
            }
        }

        let combined = chunks.joined(separator: "\n")
        if combined.count > maxChars {
            return String(combined.prefix(maxChars)) + L10n.t("\n... (diff 已截断)", "\n... (diff truncated)")
        }
        return combined
    }

    static func generatePatch(at path: String, files: [GitFileChange]) async throws -> String {
        guard !files.isEmpty else { return "" }
        let trackedPaths = files.filter { !$0.isUntracked }.map(\.path)
        let untrackedFiles = files.filter(\.isUntracked)

        var chunks: [String] = []
        if !trackedPaths.isEmpty {
            let hasHead = await hasHeadCommit(at: path)
            var args = ["diff"]
            args.append(hasHead ? "HEAD" : "--cached")
            args.append(contentsOf: ["--no-color", "--binary", "--"])
            args.append(contentsOf: trackedPaths)
            let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
            let text = result.stdout.trimmingCharacters(in: .newlines)
            if !text.isEmpty {
                chunks.append(text)
            }
        }

        if !untrackedFiles.isEmpty {
            let maxFileBytes = 5 * 1024 * 1024
            let untrackedText = await Task.detached(priority: .userInitiated) { () -> String in
                var sections: [String] = []
                for file in untrackedFiles {
                    let fullURL = URL(fileURLWithPath: path).appendingPathComponent(file.path)
                    guard let data = try? SSHGitRoute.fileData(fullURL,root:path,limit:maxFileBytes) else { continue }
                    if data.prefix(4096).contains(0) { continue }
                    let content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                    var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    let hadTrailingNewline = content.hasSuffix("\n")
                    if hadTrailingNewline && lines.last == "" {
                        lines.removeLast()
                    }
                    if lines.isEmpty {
                        sections.append(
                            "diff --git a/\(file.path) b/\(file.path)\nnew file mode 100644\n--- /dev/null\n+++ b/\(file.path)"
                        )
                    } else {
                        var addedLines = lines.map { "+\($0)" }.joined(separator: "\n")
                        if !hadTrailingNewline {
                            addedLines += "\n\\ No newline at end of file"
                        }
                        let header = "diff --git a/\(file.path) b/\(file.path)\nnew file mode 100644\n--- /dev/null\n+++ b/\(file.path)\n@@ -0,0 +1,\(lines.count) @@\n"
                        sections.append(header + addedLines)
                    }
                }
                return sections.joined(separator: "\n")
            }.value
            if !untrackedText.isEmpty {
                chunks.append(untrackedText)
            }
        }

        let combined = chunks.joined(separator: "\n")
        return combined.isEmpty ? "" : combined + "\n"
    }

    static func stageFile(at path: String, filePath: String) async throws {
        try await GitRunner.shared.run(args: ["add", "--", filePath], in: path)
    }

    static func unstageFile(at path: String, filePath: String) async throws {
        let result = try await GitRunner.shared.run(
            args: ["reset", "HEAD", "--", filePath],
            in: path,
            allowFailure: true
        )
        if !result.succeeded {
            // Unborn branch fallback (no HEAD yet)
            try await GitRunner.shared.run(args: ["rm", "--cached", "--", filePath], in: path)
        }
    }

    static func stageAll(at path: String) async throws {
        try await GitRunner.shared.run(args: ["add", "-A"], in: path)
    }

    static func unstageAll(at path: String) async throws {
        let result = try await GitRunner.shared.run(args: ["reset", "HEAD"], in: path, allowFailure: true)
        if !result.succeeded {
            try await GitRunner.shared.run(args: ["rm", "-r", "--cached", "."], in: path)
        }
    }

    private static func backupDiscard(_ root:String,_ relative:String) async throws {
        try await Task.detached {
            if let route = SSHGitRoute.route(root) {
                let path = SSHGitRoute.path(URL(fileURLWithPath:root).appendingPathComponent(relative).path)
                let reply = try route.remote.request("read",path:path)
                guard let content = reply.content,let data = Data(base64Encoded:content) else { throw LinvellCore.GitError.invalidPath }
                try LocalHistory.shared.record(data,path:path,host:route.remote.host,reason:"Git")
            } else {
                try LocalHistory.shared.beforeDiscard(root:URL(fileURLWithPath:root),relative:relative)
            }
        }.value
    }

    static func discardFile(at path: String, file: GitFileChange) async throws {
        if file.isUntracked {
            let fullURL = URL(fileURLWithPath: path).appendingPathComponent(file.path)
            if let route = SSHGitRoute.route(path) {
                _ = try await Task.detached {
                    try route.remote.trashItem(at:SSHGitRoute.path(fullURL.path),in:SSHGitRoute.path(path))
                }.value
            } else if FileManager.default.fileExists(atPath: fullURL.path) {
                try FileManager.default.trashItem(at: fullURL, resultingItemURL: nil)
            }
        } else {
            if file.workTreeKind != .deleted { try await backupDiscard(path,file.path) }
            try await GitRunner.shared.run(args: ["checkout", "--", file.path], in: path)
        }
    }

    static func stageHunk(at path: String, filePath: String, oldPath: String?, hunk: DiffHunk) async throws {
        let patch = DiffParser.buildHunkPatch(filePath: filePath, oldPath: oldPath, hunk: hunk)
        try await GitRunner.shared.run(
            args: ["apply", "--cached", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    static func unstageHunk(at path: String, filePath: String, oldPath: String?, hunk: DiffHunk) async throws {
        let patch = DiffParser.buildHunkPatch(filePath: filePath, oldPath: oldPath, hunk: hunk)
        try await GitRunner.shared.run(
            args: ["apply", "--cached", "--reverse", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    static func discardHunk(at path: String, filePath: String, oldPath: String?, hunk: DiffHunk) async throws {
        let patch = DiffParser.buildHunkPatch(filePath: filePath, oldPath: oldPath, hunk: hunk)
        try await backupDiscard(path,filePath)
        try await GitRunner.shared.run(
            args: ["apply", "--reverse", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    static func stageLines(at path: String, file: DiffFile, selectedLineIDs: Set<Int>) async throws {
        guard let patch = DiffParser.buildLinesPatch(file: file, selectedLineIDs: selectedLineIDs, action: .stage) else {
            return
        }
        try await GitRunner.shared.run(
            args: ["apply", "--cached", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    static func unstageLines(at path: String, file: DiffFile, selectedLineIDs: Set<Int>) async throws {
        guard let patch = DiffParser.buildLinesPatch(file: file, selectedLineIDs: selectedLineIDs, action: .unstage) else {
            return
        }
        try await GitRunner.shared.run(
            args: ["apply", "--cached", "--reverse", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    static func discardLines(at path: String, file: DiffFile, selectedLineIDs: Set<Int>) async throws {
        guard let patch = DiffParser.buildLinesPatch(file: file, selectedLineIDs: selectedLineIDs, action: .discard) else {
            return
        }
        try await backupDiscard(path,file.newPath)
        try await GitRunner.shared.run(
            args: ["apply", "--reverse", "--unidiff-zero"],
            in: path,
            stdinData: Data(patch.utf8)
        )
    }

    // MARK: - Commit & Sync

    static func commit(at path: String, message: String, amend: Bool = false) async throws {
        var args = ["commit", "-m", message]
        if amend {
            args.append("--amend")
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    /// 提交选中文件的工作区内容，保留选区外原有的暂存内容。
    static func commitSelectedFiles(
        at path: String,
        files: [GitFileChange],
        message: String,
        amend: Bool = false,
        expected: RepositoryStatusSummary? = nil,
        protectedPaths: Set<String> = []
    ) async throws {
        guard amend || !files.isEmpty else {
            throw GitError.commandFailed(
                args: ["commit"],
                exitCode: 1,
                stderr: L10n.t("请先勾选至少一个待提交的文件。", "Please check at least one file to commit.")
            )
        }

        // Prevent partial --only commits during an active merge resolution.
        if await currentOperation(at:path)?.kind == .merge {
            throw GitError.commandFailed(
                args: ["commit"],
                exitCode: 1,
                stderr: L10n.t(
                    "合并冲突解决阶段不支持按变更列表部分提交，请切换到「暂存区」完整提交。",
                    "Partial changelist commit is not supported during a merge. Please switch to Staging to complete the merge commit."
                )
            )
        }
        let current = try await workingChanges(at: path)
        let selectedPaths = Set(files.map(\.path))
        let liveFiles = current.changes.filter { selectedPaths.contains($0.path) }
        let headChanged = expected.map {
            $0.currentBranch != current.branch || $0.isDetachedHead != current.isDetachedHead ||
                $0.lastCommitHash != current.headOID
        } ?? false
        guard !headChanged, !current.changes.contains(where: \.isConflicted),
              files.count == selectedPaths.count, liveFiles.count == files.count,
              Set(liveFiles) == Set(files) else {
            throw GitError.commandFailed(args: ["commit"], exitCode: 1, stderr: L10n.t(
                "分支、提交或文件状态已变化，请重新检查勾选内容和冲突。",
                "Branch, HEAD or file status changed. Review your selection and conflicts."
            ))
        }

        // A literal directory path still matches its descendants. Never pass a directory
        // selection or a reused deletion path to commit --only, even if Git ignores it.
        var commitPaths: [String] = []
        for file in files {
            let renamed = file.indexKind == .renamed || file.workTreeKind == .renamed
            let deleted = file.indexKind == .deleted || file.workTreeKind == .deleted
            let removed = renamed ? file.oldPath : (deleted ? file.path : nil)
            if let removed {
                let absolute = (path as NSString).appendingPathComponent(removed)
                let occupied:Bool
                if let route = SSHGitRoute.route(path) { occupied = try await route.exists(URL(fileURLWithPath:absolute)) }
                else { occupied = (try? FileManager.default.attributesOfItem(atPath:absolute)) != nil }
                if occupied {
                    throw GitError.commandFailed(args: ["commit"], exitCode: 1, stderr: L10n.t(
                        "原路径已被占用：\(removed)。请先移走同名文件，或在暂存区确认提交范围。",
                        "The original path \(removed) is occupied. Move it aside or review the commit in Staging."
                    ))
                }
                if renamed { commitPaths.append(removed) }
            }
            commitPaths.append(file.path)
        }
        let protectedDirectories = protectedPaths.filter { $0.hasSuffix("/") }
        for item in commitPaths {
            guard !item.hasSuffix("/"), !protectedPaths.contains(item),
                  !protectedDirectories.contains(where: { item.hasPrefix($0) }) else {
                throw GitError.commandFailed(args: ["commit"], exitCode: 1, stderr: L10n.t(
                    "路径受保护或需要展开目录，请检查：\(item)",
                    "Protected path or unexpanded directory. Review \(item)."
                ))
            }
        }

        let untrackedPaths = files.filter(\.isUntracked).map(\.path)
        // 首次提交也可以指定路径，由 Git 保留选区外的索引条目。
        var args = ["--literal-pathspecs", "commit"]
        if amend { args.append("--amend") }
        args.append(contentsOf: ["--only", "-m", message])
        if !commitPaths.isEmpty { args.append(contentsOf: ["--"] + commitPaths) }

        try await withCommitIntents(at: path, untrackedPaths: untrackedPaths) {
            try await GitRunner.shared.run(args: args, in: path)
        }
    }

    static func withCommitIntents(
        at path: String, untrackedPaths: [String], commit: () async throws -> Void
    ) async throws {
        do {
            // add can update part of the index even when it exits with an error.
            if !untrackedPaths.isEmpty {
                try await GitRunner.shared.run(
                    args: ["--literal-pathspecs", "add", "--intent-to-add", "--"] + untrackedPaths,
                    in: path
                )
            }
            try await commit()
        } catch let commitError {
            do {
                try await clearCommitIntents(at: path, paths: untrackedPaths)
            } catch let cleanupError {
                throw GitError.commitCleanupFailed(
                    commit: commitError.localizedDescription,
                    cleanup: cleanupError.localizedDescription
                )
            }
            throw commitError
        }
    }

    /// 清理此次提交登记的待添加条目，跳过已被其他操作实际暂存的路径。
    private static func clearCommitIntents(at path: String, paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        // 比较 Git 的两种待添加显示模式，即使工作区文件已被删除也能找出该条目。
        let diffArgs = ["--literal-pathspecs", "diff", "--cached", "--name-only", "-z", "--no-renames"]
        let includingIntents = try await GitRunner.shared.run(
            args: diffArgs + ["--ita-visible-in-index", "--"] + paths,
            in: path
        )
        let staged = try await GitRunner.shared.run(
            args: diffArgs + ["--ita-invisible-in-index", "--"] + paths,
            in: path
        )
        let stagedPaths = Set(staged.stdout.split(separator: "\0"))
        let requested = Set(paths)
        let pendingPaths = includingIntents.stdout.split(separator: "\0")
            .filter { !stagedPaths.contains($0) }
            .map(String.init)
            .filter { requested.contains($0) }
        guard !pendingPaths.isEmpty else { return }
        try await GitRunner.shared.run(args: ["--literal-pathspecs", "rm", "--cached", "--"] + pendingPaths, in: path)
    }

    static func lastCommitMessage(at path: String) async -> (subject: String, body: String) {
        let result = try? await GitRunner.shared.run(
            args: ["log", "-1", "--format=%s%x1f%b"],
            in: path,
            allowFailure: true
        )
        guard let stdout = result?.stdout else { return ("", "") }
        let parts = stdout.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let subject = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (subject, body)
    }

    static func pull(at path: String, rebase: Bool = false) async throws {
        var args = ["pull"]
        if rebase { args.append("--rebase") }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func push(at path: String, tags: Bool = false, forceWithLease: Bool = false) async throws {
        var args = ["push"]
        if tags { args.append("--tags") }
        if forceWithLease { args.append("--force-with-lease") }
        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        if !result.succeeded {
            if result.stderr.contains("has no upstream branch") || result.stderr.contains("--set-upstream") {
                let branchResult = try await GitRunner.shared.run(args: ["rev-parse", "--abbrev-ref", "HEAD"], in: path)
                let branch = branchResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                var retryArgs = ["push", "-u", "origin", branch]
                if tags { retryArgs.append("--tags") }
                try await GitRunner.shared.run(args: retryArgs, in: path)
            } else {
                throw GitError.commandFailed(args: args, exitCode: result.exitCode, stderr: result.stderr)
            }
        }
    }

    static func fetch(at path: String, prune: Bool = true) async throws {
        var args = ["fetch", "--all"]
        if prune { args.append("--prune") }
        try await GitRunner.shared.run(args: args, in: path)
    }

    // MARK: - History & Commit Details

    static func commitLog(
        at path: String,
        allBranches: Bool = true,
        includeRemotes: Bool = true,
        topoOrder: Bool = true,
        searchQuery: String = "",
        limit: Int = 200,
        skip: Int = 0
    ) async throws -> [GitCommit] {
        // %x1e = record separator, %x1f = field separator
        let format = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        var args = ["log", "--decorate=full", "--format=\(format)", "-n", "\(limit)", "--skip=\(skip)"]
        if topoOrder {
            args.append("--topo-order")
        } else {
            args.append("--date-order")
        }
        if allBranches {
            args.append("--branches")
            args.append("--tags")
            if includeRemotes {
                args.append("--remotes")
            }
            args.append("HEAD")
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if trimmed.range(of: "^[0-9a-fA-F]{6,40}$", options: .regularExpression) != nil {
                // Hash lookup
                args.append("--grep=\(trimmed)")
            } else {
                args.append("-i")
                args.append("--grep=\(trimmed)")
            }
        }

        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        guard result.succeeded else { return [] }

        var commits: [GitCommit] = []
        let records = result.stdout.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        for record in records {
            let clean = record.trimmingCharacters(in: .newlines)
            let fields = clean.split(separator: "\u{1f}", maxSplits: 8, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 8 else { continue }
            let hash = fields[0]
            let shortHash = fields[1]
            let parents = fields[2].split(separator: " ").map(String.init)
            let authorName = fields[3]
            let authorEmail = fields[4]
            let timestamp = TimeInterval(fields[5]) ?? 0
            let refs = parseRefs(fields[6], currentBranch: nil)
            let subject = fields[7]
            let body = fields.count > 8 ? fields[8].trimmingCharacters(in: .whitespacesAndNewlines) : ""

            commits.append(GitCommit(
                hash: hash,
                shortHash: shortHash,
                parents: parents,
                authorName: authorName,
                authorEmail: authorEmail,
                authorDate: Date(timeIntervalSince1970: timestamp),
                subject: subject,
                body: body,
                refs: refs
            ))
        }
        return commits
    }

    static func commitFiles(at path: String, hash: String) async throws -> [CommitFileStat] {
        async let numstatRes = GitRunner.shared.run(
            args: ["show", "--format=", "--numstat", "-M", "-z", "-m", "--first-parent", "--end-of-options", hash, "--"],
            in: path,
            allowFailure: true
        )
        async let nameStatusRes = GitRunner.shared.run(
            args: ["show", "--format=", "--name-status", "-M", "-z", "-m", "--first-parent", "--end-of-options", hash, "--"],
            in: path,
            allowFailure: true
        )
        let numstat = try await numstatRes
        let nameStatus = try await nameStatusRes
        guard numstat.succeeded || nameStatus.succeeded else { return [] }
        let numRaw = numstat.stdout
        let nameRaw = nameStatus.stdout
        return await Task.detached(priority: .userInitiated) {
            Self.parseCompareFiles(numstatRaw: numRaw, nameStatusRaw: nameRaw).map { item in
                CommitFileStat(
                    path: item.path,
                    oldPath: item.oldPath,
                    status: item.status,
                    additions: item.additions,
                    deletions: item.deletions
                )
            }
        }.value
    }

    static func commitFileDiff(at path: String, hash: String, filePath: String, oldPath: String? = nil) async throws -> [DiffFile] {
        var args = [
            "show",
            "--no-color",
            "--no-ext-diff",
            "--no-textconv",
            "--format=",
            "--unified=3",
            "-M",
            "-m",
            "--first-parent",
            "--end-of-options",
            hash,
            "--",
            filePath
        ]
        if let oldPath, !oldPath.isEmpty, oldPath != filePath {
            args.append(oldPath)
        }
        let result = try await GitRunner.shared.run(
            args: args,
            in: path,
            allowFailure: true
        )
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            DiffParser.parse(diffText: raw)
        }.value
    }

    // MARK: - Branches

    static func branches(at path: String) async throws -> [GitBranch] {
        let sep = "\u{1f}"
        let format = "%(refname:short)\(sep)%(refname)\(sep)%(HEAD)\(sep)%(upstream:short)\(sep)%(upstream:track)\(sep)%(objectname:short)\(sep)%(contents:subject)\(sep)%(committerdate:unix)\(sep)%(upstream)\(sep)%(symref)"
        let result = try await GitRunner.shared.run(
            args: ["for-each-ref", "--format=\(format)", "refs/heads", "refs/remotes"],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return [] }

        let names = try await GitRunner.shared.run(args: ["remote"], in: path)
        let remotes = names.stdout.split(separator: "\n").map(String.init).sorted { $0.count > $1.count }
        var list: [GitBranch] = []
        for line in result.stdout.split(separator: "\n") {
            let fields = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 8 else { continue }
            let shortName = fields[0]
            let fullRef = fields[1]
            if fields.count > 9 && !fields[9].isEmpty { continue }
            let isRemote = fullRef.hasPrefix("refs/remotes/")
            let isCurrent = fields[2].trimmingCharacters(in: .whitespaces) == "*"
            let upstream = fields[3].isEmpty ? nil : fields[3]
            let track = fields[4]
            let (ahead, behind) = parseTrackCounts(track)
            let ts = TimeInterval(fields[7])
            list.append(GitBranch(
                name: shortName,
                shortName: shortName,
                fullRef: fullRef,
                isRemote: isRemote,
                isCurrent: isCurrent,
                upstream: upstream,
                upstreamRef: fields.count > 8 && !fields[8].isEmpty ? fields[8] : nil,
                remoteName: isRemote ? remotes.first { fullRef.hasPrefix("refs/remotes/\($0)/") } : nil,
                ahead: ahead,
                behind: behind,
                lastCommitHash: fields[5],
                lastCommitSubject: fields[6],
                lastCommitDate: ts.map { Date(timeIntervalSince1970: $0) }
            ))
        }
        return list.sorted { lhs, rhs in
            if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
            if lhs.isRemote != rhs.isRemote { return !lhs.isRemote }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parseTrackCounts(_ track: String) -> (Int, Int) {
        var ahead = 0
        var behind = 0
        if let range = track.range(of: #"ahead (\d+)"#, options: .regularExpression) {
            let num = track[range].split(separator: " ").last.flatMap { Int($0) } ?? 0
            ahead = num
        }
        if let range = track.range(of: #"behind (\d+)"#, options: .regularExpression) {
            let num = track[range].split(separator: " ").last.flatMap { Int($0) } ?? 0
            behind = num
        }
        return (ahead, behind)
    }

    static func checkoutBranch(at path: String, name: String) async throws {
        try await GitRunner.shared.run(args: ["checkout", name], in: path)
    }

    static func createBranch(at path: String, name: String, source: BranchCreationSource = .current, checkout: Bool = true, track: Bool = true) async throws {
        try await validateBranchName(at: path, name: name, branches: branches(at: path))
        let args: [String]
        switch source {
        case .current:
            args = checkout ? ["checkout", "-b", name] : ["branch", name]
        case .commit(let hash):
            let commit = try await branchStartCommit(at: path, input: hash)
            args = checkout ? ["checkout", "-b", name, commit.hash] : ["branch", name, commit.hash]
        case .remote(let branch):
            let tracking = track ? "--track" : "--no-track"
            args = checkout
                ? ["checkout", tracking, "-b", name, branch.fullRef]
                : ["branch", tracking, "--", name, branch.fullRef]
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func deleteBranch(at path: String, name: String, force: Bool = false) async throws {
        try await GitRunner.shared.run(args: ["branch", force ? "-D" : "-d", name], in: path)
    }

    static func mergeBranch(at path: String, name: String) async throws {
        try await GitRunner.shared.run(args: ["merge", name], in: path)
    }

    static func mergedLocalBranches(at path: String) async throws -> [String] {
        let result = try await GitRunner.shared.run(
            args: ["branch", "--merged", "--format=%(refname:short)"],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return [] }
        let current = try? await GitRunner.shared.run(args: ["rev-parse", "--abbrev-ref", "HEAD"], in: path)
        let currentName = current?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let protected = Set(["main", "master", "develop", currentName])
        return result.stdout
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !protected.contains($0) }
    }

    // MARK: - Tags

    static func tags(at path: String) async throws -> [GitTag] {
        let sep = "\u{1f}"
        let format = "%(refname:short)\(sep)%(objectname:short)\(sep)%(contents:subject)\(sep)%(creatordate:unix)"
        let result = try await GitRunner.shared.run(
            args: ["for-each-ref", "--sort=-creatordate", "--format=\(format)", "refs/tags"],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return [] }
        return result.stdout.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4 else { return nil }
            let ts = TimeInterval(fields[3])
            return GitTag(
                name: fields[0],
                targetHash: fields[1],
                message: fields[2],
                date: ts.map { Date(timeIntervalSince1970: $0) }
            )
        }
    }

    static func createTag(at path: String, name: String, target: String? = nil, message: String? = nil) async throws {
        var args = ["tag"]
        if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["-a", name, "-m", message])
        } else {
            args.append(name)
        }
        if let target, !target.isEmpty {
            args.append(target)
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func deleteTag(at path: String, name: String) async throws {
        try await GitRunner.shared.run(args: ["tag", "-d", name], in: path)
    }

    static func pushTag(at path: String, name: String) async throws {
        try await GitRunner.shared.run(args: ["push", "origin", name], in: path)
    }

    // MARK: - Stashes

    static func stashes(at path: String) async throws -> [GitStash] {
        let result = try await GitRunner.shared.run(
            args: ["stash", "list", "--format=%gd%x1f%gs%x1f%ct"],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return [] }
        return result.stdout.split(separator: "\n").enumerated().compactMap { index, line in
            let fields = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3 else { return nil }
            let ts = TimeInterval(fields[2])
            return GitStash(
                index: index,
                ref: fields[0],
                message: fields[1],
                date: ts.map { Date(timeIntervalSince1970: $0) }
            )
        }
    }

    static func saveStash(at path: String, message: String, includeUntracked: Bool) async throws {
        var args = ["stash", "push"]
        if includeUntracked { args.append("-u") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append(contentsOf: ["-m", trimmed])
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func stashFiles(
        at path: String,
        filePaths: [String],
        message: String,
        includeUntracked: Bool = true
    ) async throws {
        let uniquePaths = Array(Set(filePaths)).sorted()
        guard !uniquePaths.isEmpty else { return }
        var args = ["stash", "push"]
        if includeUntracked { args.append("-u") }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append(contentsOf: ["-m", trimmed])
        }
        args.append("--")
        args.append(contentsOf: uniquePaths)
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func applyStash(at path: String, ref: String) async throws {
        try await GitRunner.shared.run(args: ["stash", "apply", ref], in: path)
    }

    static func popStash(at path: String, ref: String) async throws {
        try await GitRunner.shared.run(args: ["stash", "pop", ref], in: path)
    }

    static func dropStash(at path: String, ref: String) async throws {
        try await GitRunner.shared.run(args: ["stash", "drop", ref], in: path)
    }

    static func stashDiff(at path: String, ref: String) async throws -> [DiffFile] {
        let result = try await GitRunner.shared.run(
            args: ["stash", "show", "-p", "--no-color", ref],
            in: path,
            allowFailure: true
        )
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            DiffParser.parse(diffText: raw)
        }.value
    }

    // MARK: - Remotes & Local Config

    static func remotes(at path: String) async throws -> [GitRemote] {
        let result = try await GitRunner.shared.run(args: ["remote", "-v"], in: path, allowFailure: true)
        guard result.succeeded else { return [] }
        var map: [String: (fetch: String, push: String)] = [:]
        for line in result.stdout.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 3 else { continue }
            let name = parts[0]
            let url = parts[1]
            let kind = parts[2]
            var entry = map[name] ?? ("", "")
            if kind.contains("fetch") { entry.fetch = url }
            if kind.contains("push") { entry.push = url }
            map[name] = entry
        }
        return map.keys.sorted().map { name in
            let entry = map[name]!
            return GitRemote(name: name, fetchURL: entry.fetch, pushURL: entry.push)
        }
    }

    static func setRemoteURL(at path: String, name: String, url: String) async throws {
        try await GitRunner.shared.run(args: ["remote", "set-url", name, url], in: path)
    }

    static func readLocalConfig(at path: String, key: String) async -> String {
        let result = try? await GitRunner.shared.run(
            args: ["config", "--local", "--get", key],
            in: path,
            allowFailure: true
        )
        return result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func writeLocalConfig(at path: String, key: String, value: String) async throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try await GitRunner.shared.run(args: ["config", "--local", "--unset", key], in: path, allowFailure: true)
        } else {
            try await GitRunner.shared.run(args: ["config", "--local", key, trimmed], in: path)
        }
    }

    // MARK: - Commit Actions

    static func cherryPick(at path: String, hash: String) async throws {
        try await GitRunner.shared.run(args: ["cherry-pick", hash], in: path)
    }

    static func revertCommit(at path: String, hash: String) async throws {
        try await GitRunner.shared.run(args: ["revert", "--no-edit", hash], in: path)
    }

    static func resetToCommit(at path: String, hash: String, mode: String) async throws {
        // mode: --soft, --mixed, --hard
        try await GitRunner.shared.run(args: ["reset", mode, hash], in: path)
    }

    // MARK: - Repo Creation & Scanning

    static func initRepository(at path: String) async throws {
        try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
    }

    static func cloneRepository(url: String, destinationParent: String, folderName: String?) async throws -> String {
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = ["clone", "--", cleanURL]
        let targetName: String
        if let folderName, !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetName = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            args.append(targetName)
        } else {
            let last = (cleanURL as NSString).lastPathComponent
            targetName = last.hasSuffix(".git") ? String(last.dropLast(4)) : last
        }
        try await GitRunner.shared.run(args: args, in: destinationParent)
        return (destinationParent as NSString).appendingPathComponent(targetName)
    }

    static func scanForRepositories(in rootPath: String, maxDepth: Int = 3) -> [String] {
        var found: [String] = []
        let fm = FileManager.default
        let ignoredNames: Set<String> = ["node_modules", ".Trash", "Library", "DerivedData", "Pods", ".build", ".git"]

        func walk(dir: String, depth: Int) {
            guard depth <= maxDepth else { return }
            if isGitRepository(at: dir) {
                found.append(dir)
                return
            }
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for item in items.sorted() {
                if item.hasPrefix(".") || ignoredNames.contains(item) { continue }
                let child = (dir as NSString).appendingPathComponent(item)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child, isDirectory: &isDir), isDir.boolValue {
                    walk(dir: child, depth: depth + 1)
                }
            }
        }
        walk(dir: rootPath, depth: 0)
        return found
    }

    // MARK: - Worktrees

    static func parseWorktreeListPorcelain(
        _ raw: String,
        currentRepoPath: String,
        existsCheck: ((String) -> Bool)? = nil
    ) -> [GitWorktree] {
        let tokens = raw.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        let canonicalCurrent = WorktreePathHelper.canonicalPath(currentRepoPath)
        var results: [GitWorktree] = []

        var entryPath: String?
        var headHash = ""
        var branch: String?
        var isDetached = false
        var isBare = false
        var isLocked = false
        var lockReason: String?
        var isPrunable = false
        var prunableReason: String?

        func flushCurrent() {
            guard let originalPath = entryPath, !originalPath.isEmpty else { return }
            let route = SSHGitRoute.route(currentRepoPath)
            let rawPath = route?.wrap(originalPath) ?? originalPath
            let standardizedPath = route == nil ? URL(fileURLWithPath: rawPath).standardizedFileURL.path : rawPath
            let canonicalEntry = WorktreePathHelper.canonicalPath(rawPath)
            let isMain = results.isEmpty
            let isCurrent = (canonicalEntry == canonicalCurrent)
            let exists = existsCheck?(rawPath) ?? (route == nil ? FileManager.default.fileExists(atPath: rawPath) : !isPrunable)

            results.append(GitWorktree(
                path: standardizedPath,
                headHash: headHash,
                branch: branch,
                isMain: isMain,
                isCurrent: isCurrent,
                isDetached: isDetached,
                isBare: isBare,
                isLocked: isLocked,
                lockReason: lockReason,
                isPrunable: isPrunable,
                prunableReason: prunableReason,
                existsOnDisk: exists
            ))

            entryPath = nil
            headHash = ""
            branch = nil
            isDetached = false
            isBare = false
            isLocked = false
            lockReason = nil
            isPrunable = false
            prunableReason = nil
        }

        for token in tokens {
            if token.isEmpty {
                flushCurrent()
                continue
            }
            if token.hasPrefix("worktree ") {
                if entryPath != nil {
                    flushCurrent()
                }
                entryPath = String(token.dropFirst("worktree ".count))
            } else if token.hasPrefix("HEAD ") {
                let rawHash = String(token.dropFirst("HEAD ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawHash.isEmpty && rawHash.allSatisfy({ $0 == "0" }) {
                    headHash = ""
                } else {
                    headHash = rawHash
                }
            } else if token.hasPrefix("branch ") {
                let fullRef = String(token.dropFirst("branch ".count))
                if fullRef.hasPrefix("refs/heads/") {
                    branch = String(fullRef.dropFirst("refs/heads/".count))
                } else {
                    branch = fullRef
                }
            } else if token == "detached" {
                isDetached = true
            } else if token == "bare" {
                isBare = true
            } else if token == "locked" {
                isLocked = true
                lockReason = nil
            } else if token.hasPrefix("locked ") {
                isLocked = true
                let reason = String(token.dropFirst("locked ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                lockReason = reason.isEmpty ? nil : reason
            } else if token == "prunable" {
                isPrunable = true
                prunableReason = nil
            } else if token.hasPrefix("prunable ") {
                isPrunable = true
                let reason = String(token.dropFirst("prunable ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                prunableReason = reason.isEmpty ? nil : reason
            }
        }
        flushCurrent()

        return results
    }

    static func worktrees(at path: String) async throws -> [GitWorktree] {
        let result = try await GitRunner.shared.run(
            args: ["worktree", "list", "--porcelain", "-z"],
            in: path
        )
        return parseWorktreeListPorcelain(result.stdout, currentRepoPath: path)
    }

    static func worktreeQuickStatus(at path: String) async -> (dirtyCount: Int, ahead: Int, behind: Int)? {
        guard isGitRepository(at: path) else { return nil }
        guard let result = try? await GitRunner.shared.run(
            args: ["status", "--porcelain=v2", "--branch", "-z"],
            in: path,
            allowFailure: true
        ), result.succeeded else {
            return nil
        }
        let parsed = parsePorcelainV2Status(result.stdout)
        return (parsed.changes.count, parsed.ahead, parsed.behind)
    }

    static func addWorktree(at path: String, destinationPath: String, mode: WorktreeBranchMode) async throws {
        var args = ["worktree", "add"]
        switch mode {
        case .newBranch(let name, let startPoint):
            args.append(contentsOf: ["-b", name, destinationPath])
            if let startPoint, !startPoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                args.append(startPoint.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        case .existingBranch(let name, let isRemote):
            if isRemote {
                let localName: String
                if let slashIndex = name.firstIndex(of: "/") {
                    localName = String(name[name.index(after: slashIndex)...])
                } else {
                    localName = name
                }
                let verify = try await GitRunner.shared.run(
                    args: ["show-ref", "--verify", "--quiet", "refs/heads/\(localName)"],
                    in: path,
                    allowFailure: true
                )
                if verify.succeeded {
                    args.append(contentsOf: [destinationPath, localName])
                } else {
                    args.append(contentsOf: ["--track", "-b", localName, destinationPath, name])
                }
            } else {
                args.append(contentsOf: [destinationPath, name])
            }
        case .detachedHead(let startPoint):
            args.append(contentsOf: ["--detach", destinationPath, startPoint])
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func removeWorktree(at path: String, worktreePath: String, force: Bool = false) async throws {
        let args = force
            ? ["worktree", "remove", "--force", worktreePath]
            : ["worktree", "remove", worktreePath]
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func lockWorktree(at path: String, worktreePath: String, reason: String? = nil) async throws {
        var args = ["worktree", "lock"]
        if let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            args.append(contentsOf: ["--reason", reason])
        }
        args.append(worktreePath)
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func unlockWorktree(at path: String, worktreePath: String) async throws {
        try await GitRunner.shared.run(args: ["worktree", "unlock", worktreePath], in: path)
    }

    static func moveWorktree(at path: String, fromPath: String, toPath: String) async throws {
        try await GitRunner.shared.run(args: ["worktree", "move", fromPath, toPath], in: path)
    }

    static func pruneWorktrees(at path: String) async throws {
        try await GitRunner.shared.run(args: ["worktree", "prune"], in: path)
    }

    // MARK: - Conflict Resolution & In-Progress Operations

    static func currentOperation(at path:String) async -> GitOperationInProgress? {
        guard let route = SSHGitRoute.route(path) else { return operationInProgress(at:path) }
        guard !route.repository.usesCustomExecutor else { return nil }
        let states = await Task.detached {
            try? route.remote.request("git-state",path:SSHGitRoute.path(path)).fileStates
        }.value
        guard let states else { return nil }
        return operationInProgress(at:path,states:states)
    }

    static func operationInProgress(at path: String,states:[String:String]? = nil) -> GitOperationInProgress? {
        guard let gitDir = states == nil ? resolveGitDirectory(at:path) : "/" else { return nil }
        func exists(_ file:String) -> Bool {
            if let states { return states[String(file.dropFirst())] != nil }
            return FileManager.default.fileExists(atPath:file)
        }
        func readTrimmed(_ relativePath:String) -> String? {
            let file = (gitDir as NSString).appendingPathComponent(relativePath)
            let text = states == nil ? try? String(contentsOfFile:file,encoding:.utf8) : states?[relativePath]
            guard let trimmed = text?.trimmingCharacters(in:.whitespacesAndNewlines),!trimmed.isEmpty else { return nil }
            return trimmed
        }

        let rebaseMerge = (gitDir as NSString).appendingPathComponent("rebase-merge")
        let rebaseApply = (gitDir as NSString).appendingPathComponent("rebase-apply")
        if exists(rebaseMerge) || exists(rebaseApply) {
            let folder = exists(rebaseMerge) ? "rebase-merge" : "rebase-apply"
            let headName = readTrimmed("\(folder)/head-name")?.replacingOccurrences(of: "refs/heads/", with: "")
            let msgNum = readTrimmed("\(folder)/msgnum")
            let endNum = readTrimmed("\(folder)/end")
            let label: String?
            if let headName, let msgNum, let endNum {
                label = "\(headName) (\(msgNum)/\(endNum))"
            } else if let msgNum, let endNum {
                label = "\(msgNum)/\(endNum)"
            } else {
                label = headName
            }
            let isPausedForEdit = exists((gitDir as NSString).appendingPathComponent("rebase-merge/stopped-sha"))
            return GitOperationInProgress(
                kind: .rebase,
                sourceLabel: label,
                defaultCommitMessage: readTrimmed("MERGE_MSG"),
                isPausedForEdit: isPausedForEdit
            )
        }

        let mergeHead = (gitDir as NSString).appendingPathComponent("MERGE_HEAD")
        if exists(mergeHead) {
            let mergeMsg = readTrimmed("MERGE_MSG")
            let source: String? = mergeMsg.flatMap { msg in
                let firstLine = msg.components(separatedBy: .newlines).first ?? ""
                if let range = firstLine.range(of: "'([^']+)'", options: .regularExpression) {
                    return String(firstLine[range]).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                }
                return nil
            }
            return GitOperationInProgress(
                kind: .merge,
                sourceLabel: source,
                defaultCommitMessage: mergeMsg
            )
        }

        let cherryPickHead = (gitDir as NSString).appendingPathComponent("CHERRY_PICK_HEAD")
        if exists(cherryPickHead) {
            let hash = readTrimmed("CHERRY_PICK_HEAD").map { String($0.prefix(7)) }
            return GitOperationInProgress(
                kind: .cherryPick,
                sourceLabel: hash,
                defaultCommitMessage: readTrimmed("MERGE_MSG")
            )
        }

        let revertHead = (gitDir as NSString).appendingPathComponent("REVERT_HEAD")
        if exists(revertHead) {
            let hash = readTrimmed("REVERT_HEAD").map { String($0.prefix(7)) }
            return GitOperationInProgress(
                kind: .revert,
                sourceLabel: hash,
                defaultCommitMessage: readTrimmed("MERGE_MSG")
            )
        }

        return nil
    }

    static func resolveConflictUsingOurs(at path: String, filePath: String) async throws {
        try await GitRunner.shared.run(args: ["checkout", "--ours", "--", filePath], in: path)
        try await GitRunner.shared.run(args: ["add", "--", filePath], in: path)
    }

    static func resolveConflictUsingTheirs(at path: String, filePath: String) async throws {
        try await GitRunner.shared.run(args: ["checkout", "--theirs", "--", filePath], in: path)
        try await GitRunner.shared.run(args: ["add", "--", filePath], in: path)
    }

    static func resolveConflictByDeleting(at path: String, filePath: String) async throws {
        try await GitRunner.shared.run(args: ["rm", "-f", "--", filePath], in: path)
    }

    static func saveResolvedFileAndStage(at path: String, filePath: String, content: String) async throws {
        let fullURL = URL(fileURLWithPath: path).appendingPathComponent(filePath)
        if let route = SSHGitRoute.route(path) {
            try await route.save(Data(content.utf8),at:fullURL,root:path)
            try await GitRunner.shared.run(args:["add","--",filePath],in:path)
            return
        }
        let parent = fullURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try Data(content.utf8).write(to: fullURL, options: .atomic)
        try await GitRunner.shared.run(args: ["add", "--", filePath], in: path)
    }

    static func abortOperation(at path: String, kind: GitOperationKind) async throws {
        let args: [String]
        switch kind {
        case .merge: args = ["merge", "--abort"]
        case .rebase: args = ["rebase", "--abort"]
        case .cherryPick: args = ["cherry-pick", "--abort"]
        case .revert: args = ["revert", "--abort"]
        }
        try await GitRunner.shared.run(args: args, in: path)
    }

    static func continueOperation(at path: String, kind: GitOperationKind) async throws {
        let args: [String]
        switch kind {
        case .merge: args = ["-c", "core.editor=true", "commit", "--no-edit"]
        case .rebase: args = ["-c", "core.editor=true", "rebase", "--continue"]
        case .cherryPick: args = ["-c", "core.editor=true", "cherry-pick", "--continue"]
        case .revert: args = ["-c", "core.editor=true", "revert", "--continue"]
        }
        try await GitRunner.shared.run(
            args: args,
            in: path,
            extraEnvironment: ["GIT_EDITOR": "true", "EDITOR": "true"]
        )
    }

    // MARK: - File Inspection (History, Blame, Historical File Tree)

    static func commitInfo(at path: String, hash: String) async throws -> GitCommit? {
        let format = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        let result = try await GitRunner.shared.run(
            args: ["log", "-1", "--decorate=full", "--format=\(format)", hash],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return nil }
        let records = result.stdout.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        guard let record = records.first else { return nil }
        let clean = record.trimmingCharacters(in: .newlines)
        let fields = clean.split(separator: "\u{1f}", maxSplits: 8, omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 8 else { return nil }
        return GitCommit(
            hash: fields[0],
            shortHash: fields[1],
            parents: fields[2].split(separator: " ").map(String.init),
            authorName: fields[3],
            authorEmail: fields[4],
            authorDate: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0),
            subject: fields[7],
            body: fields.count > 8 ? fields[8].trimmingCharacters(in: .whitespacesAndNewlines) : "",
            refs: parseRefs(fields[6], currentBranch: nil)
        )
    }

    static func parseFileHistoryOutput(_ raw: String, fallbackPath: String) -> [FileHistoryEntry] {
        var entries: [FileHistoryEntry] = []
        let records = raw.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        for record in records {
            let fields = record.split(separator: "\u{1f}", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 9 else { continue }
            let hash = fields[0].trimmingCharacters(in: .newlines)
            guard !hash.isEmpty else { continue }
            let shortHash = fields[1]
            let parents = fields[2].split(separator: " ").map(String.init)
            let authorName = fields[3]
            let authorEmail = fields[4]
            let timestamp = TimeInterval(fields[5]) ?? 0
            let refs = parseRefs(fields[6], currentBranch: nil)
            let subject = fields[7]
            let body = fields[8].trimmingCharacters(in: .whitespacesAndNewlines)

            let commit = GitCommit(
                hash: hash,
                shortHash: shortHash,
                parents: parents,
                authorName: authorName,
                authorEmail: authorEmail,
                authorDate: Date(timeIntervalSince1970: timestamp),
                subject: subject,
                body: body,
                refs: refs
            )

            var changeStatus = "M"
            var previousPath: String? = nil
            var entryPath = fallbackPath

            if fields.count > 9 {
                let newlineSet = CharacterSet.newlines
                let tokens = fields[9]
                    .split(separator: "\0", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: newlineSet) }
                    .filter { !$0.isEmpty }
                if let first = tokens.first {
                    if (first.hasPrefix("R") || first.hasPrefix("C")) && tokens.count >= 3 {
                        changeStatus = String(first.prefix(1))
                        previousPath = tokens[1]
                        entryPath = tokens[2]
                    } else if tokens.count >= 2 {
                        changeStatus = String(first.prefix(1))
                        entryPath = tokens[1]
                    }
                }
            }

            entries.append(FileHistoryEntry(
                commit: commit,
                filePath: entryPath,
                previousPath: previousPath,
                changeStatus: changeStatus
            ))
        }
        return entries
    }

    static func fileHistory(
        at path: String,
        filePath: String,
        revision: String? = nil,
        searchQuery: String = "",
        followRenames: Bool = true,
        limit: Int = 200,
        skip: Int = 0
    ) async throws -> [FileHistoryEntry] {
        let format = "%x1e%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x1f"
        var args = ["log", "--decorate=full", "--format=\(format)", "--name-status", "-M", "-z", "-n", "\(limit)", "--skip=\(skip)"]
        if followRenames {
            args.append("--follow")
        }
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            args.append("-i")
            args.append("--grep=\(trimmedSearch)")
        }
        if let revision, !revision.isEmpty {
            args.append(revision)
        }
        args.append("--")
        args.append(filePath)

        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        guard result.succeeded else { return [] }
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            Self.parseFileHistoryOutput(raw, fallbackPath: filePath)
        }.value
    }

    static func parseBlamePorcelain(_ raw: String, fallbackPath: String) -> [GitBlameLine] {
        let uncommittedHash = String(repeating: "0", count: 40)
        var draftLines: [(
            commitHash: String,
            origLine: Int,
            finalLine: Int,
            authorName: String,
            authorEmail: String,
            authorTime: TimeInterval,
            summary: String,
            previousHash: String?,
            previousPath: String?,
            filename: String,
            content: String
        )] = []

        var currentHash: String? = nil
        var origLine = 0
        var finalLine = 0
        var authorName = ""
        var authorEmail = ""
        var authorTime: TimeInterval = 0
        var summary = ""
        var previousHash: String? = nil
        var previousPath: String? = nil
        var filename = fallbackPath

        func isFortyHex(_ s: Substring) -> Bool {
            s.count == 40 && s.allSatisfy(\.isHexDigit)
        }

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            if rawLine.hasPrefix("\t") {
                if let hash = currentHash {
                    var content = String(rawLine.dropFirst())
                    if content.hasSuffix("\r") {
                        content.removeLast()
                    }
                    draftLines.append((
                        commitHash: hash,
                        origLine: origLine,
                        finalLine: finalLine,
                        authorName: authorName,
                        authorEmail: authorEmail,
                        authorTime: authorTime,
                        summary: summary,
                        previousHash: previousHash,
                        previousPath: previousPath,
                        filename: filename,
                        content: content
                    ))
                }
                currentHash = nil
                origLine = 0
                finalLine = 0
                authorName = ""
                authorEmail = ""
                authorTime = 0
                summary = ""
                previousHash = nil
                previousPath = nil
                filename = fallbackPath
                continue
            }

            if rawLine.isEmpty { continue }

            if currentHash == nil {
                let parts = rawLine.split(separator: " ")
                if parts.count >= 3, isFortyHex(parts[0]) {
                    currentHash = String(parts[0])
                    origLine = Int(parts[1]) ?? 0
                    finalLine = Int(parts[2]) ?? 0
                }
                continue
            }

            var lineStr = String(rawLine)
            if lineStr.hasSuffix("\r") {
                lineStr.removeLast()
            }

            if lineStr.hasPrefix("author ") {
                authorName = String(lineStr.dropFirst("author ".count))
            } else if lineStr.hasPrefix("author-mail ") {
                var mail = String(lineStr.dropFirst("author-mail ".count))
                if mail.hasPrefix("<") && mail.hasSuffix(">") && mail.count >= 2 {
                    mail = String(mail.dropFirst().dropLast())
                }
                authorEmail = mail
            } else if lineStr.hasPrefix("author-time ") {
                authorTime = TimeInterval(lineStr.dropFirst("author-time ".count)) ?? 0
            } else if lineStr.hasPrefix("summary ") {
                summary = String(lineStr.dropFirst("summary ".count))
            } else if lineStr.hasPrefix("previous ") {
                let rest = lineStr.dropFirst("previous ".count)
                let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2 {
                    previousHash = String(parts[0])
                    previousPath = String(parts[1])
                } else if parts.count == 1 {
                    previousHash = String(parts[0])
                    previousPath = nil
                }
            } else if lineStr.hasPrefix("filename ") {
                filename = String(lineStr.dropFirst("filename ".count))
            }
            // Ignore boundary, committer-*, author-tz, etc.
        }

        let committedTimes = draftLines
            .filter { $0.commitHash != uncommittedHash && $0.authorTime > 0 }
            .map(\.authorTime)
        let minTime = committedTimes.min() ?? 0
        let maxTime = committedTimes.max() ?? 0
        let timeSpan = maxTime - minTime

        var result: [GitBlameLine] = []
        result.reserveCapacity(draftLines.count)
        var prevHash: String? = nil

        for item in draftLines {
            let isUncommitted = item.commitHash == uncommittedHash
            let isBlockStart = (prevHash != item.commitHash)
            prevHash = item.commitHash

            let rank: Double
            if isUncommitted {
                rank = 1.0
            } else if timeSpan > 0 && item.authorTime > 0 {
                rank = min(1.0, max(0.0, (item.authorTime - minTime) / timeSpan))
            } else {
                rank = 1.0
            }

            result.append(GitBlameLine(
                commitHash: item.commitHash,
                shortHash: isUncommitted ? "WIP" : String(item.commitHash.prefix(7)),
                isUncommitted: isUncommitted,
                originalLineNumber: item.origLine,
                finalLineNumber: item.finalLine,
                authorName: isUncommitted ? L10n.t("未提交", "Uncommitted") : item.authorName,
                authorEmail: item.authorEmail,
                authorDate: Date(timeIntervalSince1970: item.authorTime),
                summary: isUncommitted ? L10n.t("工作区尚未提交的修改", "Not committed yet") : item.summary,
                previousCommitHash: item.previousHash,
                previousFilePath: item.previousPath,
                filePathAtCommit: item.filename,
                content: item.content,
                isBlockStart: isBlockStart,
                ageRank: rank
            ))
        }
        return result
    }

    static func fileBlame(
        at path: String,
        filePath: String,
        revision: String? = nil
    ) async throws -> [GitBlameLine] {
        var args = ["blame", "--line-porcelain"]
        if let revision, !revision.isEmpty {
            args.append(revision)
        }
        args.append("--")
        args.append(filePath)

        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        guard result.succeeded else { return [] }
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            Self.parseBlamePorcelain(raw, fallbackPath: filePath)
        }.value
    }

    static func parseLsTreeOutput(_ raw: String) -> [GitTreeEntry] {
        var entries: [GitTreeEntry] = []
        for record in raw.split(separator: "\0", omittingEmptySubsequences: true) {
            guard let tabIndex = record.firstIndex(of: "\t") else { continue }
            let meta = record[..<tabIndex]
            let entryPath = String(record[record.index(after: tabIndex)...])
            guard !entryPath.isEmpty else { continue }

            let parts = meta.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 4 else { continue }
            let mode = String(parts[0])
            let objectType = String(parts[1])
            let objectHash = String(parts[2])
            let sizeStr = String(parts[3])
            let size: Int64? = sizeStr == "-" ? nil : Int64(sizeStr)

            entries.append(GitTreeEntry(
                path: entryPath,
                mode: mode,
                objectType: objectType,
                objectHash: objectHash,
                size: size
            ))
        }
        return entries
    }

    static func commitTreeEntries(at path: String, hash: String) async throws -> [GitTreeEntry] {
        let result = try await GitRunner.shared.run(
            args: ["ls-tree", "-r", "-l", "-z", hash],
            in: path,
            allowFailure: true
        )
        guard result.succeeded else { return [] }
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            Self.parseLsTreeOutput(raw)
        }.value
    }

    static func fileContentData(at path: String, revision: String, filePath: String) async throws -> Data {
        let result = try await GitRunner.shared.runRawData(
            args: ["show", "\(revision):\(filePath)"],
            in: path
        )
        return result.stdoutData
    }

    static func fileContent(
        at path: String,
        revision: String,
        filePath: String,
        maxBytes: Int = 1_500_000
    ) async throws -> HistoricalFileContent {
        let data = try await fileContentData(at: path, revision: revision, filePath: filePath)
        return await Task.detached(priority: .userInitiated) {
            let byteSize = data.count
            let isBinary = data.prefix(8192).contains(0)
            if isBinary {
                return HistoricalFileContent(
                    commitHash: revision,
                    filePath: filePath,
                    isBinary: true,
                    isTruncated: false,
                    byteSize: byteSize,
                    text: "",
                    lines: []
                )
            }
            let isTruncated = byteSize > maxBytes
            let slice = isTruncated ? data.prefix(maxBytes) : data[...]
            let decoded = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
            var lines = decoded.split(separator: "\n", omittingEmptySubsequences: false).map { rawLine -> String in
                var s = String(rawLine)
                if s.hasSuffix("\r") { s.removeLast() }
                return s
            }
            if lines.count > 1 && lines.last?.isEmpty == true && decoded.hasSuffix("\n") {
                lines.removeLast()
            }
            return HistoricalFileContent(
                commitHash: revision,
                filePath: filePath,
                isBinary: false,
                isTruncated: isTruncated,
                byteSize: byteSize,
                text: decoded,
                lines: lines
            )
        }.value
    }

    static func fileDiffBetweenRevisions(
        at path: String,
        filePath: String,
        oldRevision: String,
        oldFilePath: String? = nil,
        newRevision: String? = nil
    ) async throws -> [DiffFile] {
        let sourcePath = (oldFilePath?.isEmpty == false) ? oldFilePath! : filePath
        let rawDiff: String

        if let newRevision, !newRevision.isEmpty {
            let result = try await GitRunner.shared.run(
                args: ["diff", "--no-color", "--unified=3", "\(oldRevision):\(sourcePath)", "\(newRevision):\(filePath)"],
                in: path,
                allowFailure: true
            )
            rawDiff = result.stdout
        } else if sourcePath == filePath {
            let result = try await GitRunner.shared.run(
                args: ["diff", "--no-color", "--unified=3", oldRevision, "--", filePath],
                in: path,
                allowFailure: true
            )
            rawDiff = result.stdout
        } else {
            let workingURL = URL(fileURLWithPath: path).appendingPathComponent(filePath)
            if try await SSHGitRoute.route(path)?.exists(workingURL) ?? FileManager.default.fileExists(atPath:workingURL.path) {
                let direct = try await GitRunner.shared.run(
                    args: ["diff", "--no-color", "--unified=3", "\(oldRevision):\(sourcePath)", "--", filePath],
                    in: path,
                    allowFailure: true
                )
                if direct.succeeded || !direct.stdout.isEmpty {
                    rawDiff = direct.stdout
                } else {
                    let fallback = try await GitRunner.shared.run(
                        args: ["diff", "--no-color", "--unified=3", "-M", oldRevision, "--", filePath, sourcePath],
                        in: path,
                        allowFailure: true
                    )
                    rawDiff = fallback.stdout
                }
            } else {
                let fallback = try await GitRunner.shared.run(
                    args: ["diff", "--no-color", "--unified=3", "-M", oldRevision, "--", filePath, sourcePath],
                    in: path,
                    allowFailure: true
                )
                rawDiff = fallback.stdout
            }
        }

        return await Task.detached(priority: .userInitiated) {
            DiffParser.parse(diffText: rawDiff)
        }.value
    }

    static func restoreFile(
        at path: String,
        filePath: String,
        fromRevision revision: String,
        targetPath: String? = nil
    ) async throws {
        let resolvedTarget = (targetPath?.isEmpty == false) ? targetPath! : filePath
        if resolvedTarget == filePath {
            try await GitRunner.shared.run(
                args: ["restore", "--source=\(revision)", "--worktree", "--", filePath],
                in: path
            )
        } else {
            let data = try await fileContentData(at: path, revision: revision, filePath: filePath)
            let destURL = URL(fileURLWithPath: path).appendingPathComponent(resolvedTarget)
            if let route = SSHGitRoute.route(path) {
                try await route.save(data,at:destURL,root:path)
                return
            }
            let parent = destURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try data.write(to: destURL, options: .atomic)
        }
    }

    // MARK: - Revision Compare

    static func compareSpecArgs(
        base: CompareEndpoint,
        target: CompareEndpoint,
        mode: CompareDiffMode
    ) -> [String] {
        if base.isWorkingTree && target.isWorkingTree {
            return []
        }
        if target.isWorkingTree {
            return [base.ref]
        }
        if base.isWorkingTree {
            return ["-R", target.ref]
        }
        switch mode {
        case .twoDot:
            return [base.ref, target.ref]
        case .threeDot:
            return ["\(base.ref)...\(target.ref)"]
        }
    }

    static func parseCompareFiles(numstatRaw: String, nameStatusRaw: String) -> [CompareFileStat] {
        var orderedStatus: [(status: String, oldPath: String?, path: String)] = []
        let statusTokens = nameStatusRaw
            .split(separator: "\0", omittingEmptySubsequences: false)
            .map(String.init)
        var sIdx = 0
        while sIdx < statusTokens.count {
            let code = statusTokens[sIdx]
            if code.isEmpty {
                sIdx += 1
                continue
            }
            let letter = String(code.prefix(1))
            if (letter == "R" || letter == "C") && sIdx + 2 < statusTokens.count {
                let oldPath = statusTokens[sIdx + 1]
                let newPath = statusTokens[sIdx + 2]
                orderedStatus.append((status: letter, oldPath: oldPath, path: newPath))
                sIdx += 3
            } else if sIdx + 1 < statusTokens.count {
                let filePath = statusTokens[sIdx + 1]
                orderedStatus.append((status: letter, oldPath: nil, path: filePath))
                sIdx += 2
            } else {
                break
            }
        }

        var numstatMap: [String: (additions: Int, deletions: Int, isBinary: Bool, oldPath: String?)] = [:]
        var numstatOrder: [String] = []
        let numTokens = numstatRaw
            .split(separator: "\0", omittingEmptySubsequences: false)
            .map(String.init)
        var nIdx = 0
        while nIdx < numTokens.count {
            let entry = numTokens[nIdx]
            if entry.isEmpty {
                nIdx += 1
                continue
            }
            let parts = entry.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 3 else {
                nIdx += 1
                continue
            }
            let addStr = String(parts[0])
            let delStr = String(parts[1])
            let pathPart = String(parts[2])
            let isBinary = (addStr == "-" || delStr == "-")
            let additions = Int(addStr) ?? 0
            let deletions = Int(delStr) ?? 0

            if pathPart.isEmpty && nIdx + 2 < numTokens.count {
                let oldPath = numTokens[nIdx + 1]
                let newPath = numTokens[nIdx + 2]
                numstatMap[newPath] = (additions, deletions, isBinary, oldPath)
                numstatOrder.append(newPath)
                nIdx += 3
            } else {
                numstatMap[pathPart] = (additions, deletions, isBinary, nil)
                numstatOrder.append(pathPart)
                nIdx += 1
            }
        }

        if !orderedStatus.isEmpty {
            return orderedStatus.map { item in
                let stat = numstatMap[item.path]
                return CompareFileStat(
                    path: item.path,
                    oldPath: item.oldPath ?? stat?.oldPath,
                    status: item.status,
                    additions: stat?.additions ?? 0,
                    deletions: stat?.deletions ?? 0,
                    isBinary: stat?.isBinary ?? false
                )
            }
        }

        return numstatOrder.compactMap { filePath in
            guard let stat = numstatMap[filePath] else { return nil }
            return CompareFileStat(
                path: filePath,
                oldPath: stat.oldPath,
                status: stat.oldPath != nil ? "R" : "M",
                additions: stat.additions,
                deletions: stat.deletions,
                isBinary: stat.isBinary
            )
        }
    }

    static func compareFiles(
        at path: String,
        base: CompareEndpoint,
        target: CompareEndpoint,
        mode: CompareDiffMode
    ) async throws -> [CompareFileStat] {
        let spec = compareSpecArgs(base: base, target: target, mode: mode)
        guard !spec.isEmpty else { return [] }

        async let numstatRes = GitRunner.shared.run(
            args: ["diff", "--numstat", "-M", "-z"] + spec,
            in: path,
            allowFailure: true
        )
        async let nameStatusRes = GitRunner.shared.run(
            args: ["diff", "--name-status", "-M", "-z"] + spec,
            in: path,
            allowFailure: true
        )
        let numstat = try await numstatRes
        let nameStatus = try await nameStatusRes
        guard numstat.succeeded || nameStatus.succeeded else { return [] }
        let numRaw = numstat.stdout
        let nameRaw = nameStatus.stdout
        return await Task.detached(priority: .userInitiated) {
            Self.parseCompareFiles(numstatRaw: numRaw, nameStatusRaw: nameRaw)
        }.value
    }

    static func compareFileDiff(
        at path: String,
        base: CompareEndpoint,
        target: CompareEndpoint,
        mode: CompareDiffMode,
        filePath: String,
        oldPath: String? = nil
    ) async throws -> [DiffFile] {
        let spec = compareSpecArgs(base: base, target: target, mode: mode)
        guard !spec.isEmpty else { return [] }
        var args = ["diff", "--no-color", "--unified=3", "-M"] + spec + ["--", filePath]
        if let oldPath, !oldPath.isEmpty, oldPath != filePath {
            args.append(oldPath)
        }
        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        let raw = result.stdout
        return await Task.detached(priority: .userInitiated) {
            DiffParser.parse(diffText: raw)
        }.value
    }

    static func compareCommits(
        at path: String,
        baseRef: String,
        targetRef: String,
        limit: Int = 200
    ) async throws -> (ahead: [GitCommit], behindCount: Int) {
        let format = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        async let aheadRes = GitRunner.shared.run(
            args: ["log", "--decorate=full", "--format=\(format)", "-n", "\(limit)", "\(baseRef)..\(targetRef)"],
            in: path,
            allowFailure: true
        )
        async let behindRes = GitRunner.shared.run(
            args: ["rev-list", "--count", "\(targetRef)..\(baseRef)"],
            in: path,
            allowFailure: true
        )
        let aheadResult = try await aheadRes
        let behindResult = try await behindRes

        let aheadRaw = aheadResult.succeeded ? aheadResult.stdout : ""
        let aheadCommits = await Task.detached(priority: .userInitiated) { () -> [GitCommit] in
            var commits: [GitCommit] = []
            let records = aheadRaw.split(separator: "\u{1e}", omittingEmptySubsequences: true)
            for record in records {
                let clean = record.trimmingCharacters(in: .newlines)
                let fields = clean.split(separator: "\u{1f}", maxSplits: 8, omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 8 else { continue }
                commits.append(GitCommit(
                    hash: fields[0],
                    shortHash: fields[1],
                    parents: fields[2].split(separator: " ").map(String.init),
                    authorName: fields[3],
                    authorEmail: fields[4],
                    authorDate: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0),
                    subject: fields[7],
                    body: fields.count > 8 ? fields[8].trimmingCharacters(in: .whitespacesAndNewlines) : "",
                    refs: Self.parseRefs(fields[6], currentBranch: nil)
                ))
            }
            return commits
        }.value

        let behindCount = behindResult.succeeded
            ? (Int(behindResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
            : 0
        return (ahead: aheadCommits, behindCount: behindCount)
    }

    static func compareSummary(
        at path: String,
        base: CompareEndpoint,
        target: CompareEndpoint,
        mode: CompareDiffMode
    ) async throws -> CompareSummary {
        if base.isWorkingTree || target.isWorkingTree {
            let files = try await compareFiles(at: path, base: base, target: target, mode: mode)
            return CompareSummary(files: files, commitsAhead: [], commitsBehindCount: 0)
        }
        async let filesTask = compareFiles(at: path, base: base, target: target, mode: mode)
        async let commitsTask = compareCommits(at: path, baseRef: base.ref, targetRef: target.ref)
        let files = try await filesTask
        let commitsInfo = try await commitsTask
        return CompareSummary(
            files: files,
            commitsAhead: commitsInfo.ahead,
            commitsBehindCount: commitsInfo.behindCount
        )
    }
}
