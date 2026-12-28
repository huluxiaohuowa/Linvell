import Foundation

extension GitService {
    static func reflog(
        at path: String,
        ref: String = "HEAD",
        limit: Int = 200,
        skip: Int = 0
    ) async throws -> [GitReflogEntry] {
        let format = "%H%x1f%h%x1f%gd%x1f%gs%x1f%s%x1f%an%x1f%ct%x1f%D%x1e"
        let args = [
            "reflog", "show", ref,
            "-n", "\(limit)",
            "--skip=\(skip)",
            "--date=unix",
            "--decorate=full",
            "--format=\(format)"
        ]
        let result = try await GitRunner.shared.run(args: args, in: path, allowFailure: true)
        guard result.succeeded else { return [] }
        return parseReflogOutput(result.stdout, ref: ref, baseIndex: skip)
    }

    static func parseReflogOutput(_ raw: String, ref: String, baseIndex: Int = 0) -> [GitReflogEntry] {
        guard !raw.isEmpty else { return [] }
        let records = raw.split(separator: "\u{1e}", omittingEmptySubsequences: true)
        var entries: [GitReflogEntry] = []
        entries.reserveCapacity(records.count)

        for (offset, record) in records.enumerated() {
            let clean = record.trimmingCharacters(in: .newlines)
            let fields = clean.split(separator: "\u{1f}", maxSplits: 7, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 7 else { continue }

            let hash = fields[0]
            guard !hash.isEmpty else { continue }
            let shortHash = fields[1]
            let rawSelector = fields[2]
            let message = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let subject = fields[4]
            let authorName = fields[5]
            let commitTimestamp = TimeInterval(fields[6]) ?? 0
            let refs = fields.count > 7 ? parseRefs(fields[7], currentBranch: nil) : []

            let actionTimestamp = extractReflogTimestamp(from: rawSelector) ?? commitTimestamp
            let index = baseIndex + offset
            let displaySelector = "\(ref)@{\(index)}"
            let kind = GitReflogActionKind.classify(message)
            let actionTitle: String
            if let colon = message.firstIndex(of: ":") {
                actionTitle = String(message[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                actionTitle = message
            }

            entries.append(GitReflogEntry(
                id: "\(displaySelector)-\(hash)",
                hash: hash,
                shortHash: shortHash,
                selector: displaySelector,
                selectorIndex: index,
                actionKind: kind,
                actionTitle: actionTitle,
                message: message,
                commitSubject: subject,
                authorName: authorName,
                actionDate: Date(timeIntervalSince1970: actionTimestamp),
                refs: refs
            ))
        }
        return entries
    }

    private static func extractReflogTimestamp(from selector: String) -> TimeInterval? {
        guard let openBrace = selector.lastIndex(of: "{"),
              let closeBrace = selector.lastIndex(of: "}"),
              openBrace < closeBrace else {
            return nil
        }
        let inner = selector[selector.index(after: openBrace)..<closeBrace]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TimeInterval(inner)
    }

    static func recoverCommitAsBranch(
        at path: String,
        branchName: String,
        commitHash: String,
        checkout: Bool = true
    ) async throws {
        let existing = try await branches(at: path)
        try await validateBranchName(at: path, name: branchName, branches: existing)
        if checkout {
            try await GitRunner.shared.run(args: ["checkout", "-b", branchName, commitHash], in: path)
        } else {
            try await GitRunner.shared.run(args: ["branch", "--", branchName, commitHash], in: path)
        }
    }
}
