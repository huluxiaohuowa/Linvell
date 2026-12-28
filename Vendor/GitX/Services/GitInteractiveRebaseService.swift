import Foundation

extension GitService {
    static func rebase(
        at path: String,
        onto targetRef: String,
        autoStash: Bool = false
    ) async throws -> InteractiveRebaseOutcome {
        var args = ["-c", "core.editor=true", "rebase"]
        if autoStash {
            args.append("--autostash")
        }
        args.append(targetRef)

        let result = try await GitRunner.shared.run(
            args: args,
            in: path,
            allowFailure: true,
            extraEnvironment: ["GIT_EDITOR": "true", "EDITOR": "true"]
        )

        if let op = await currentOperation(at: path), op.kind == .rebase {
            let status = (try? await workingChanges(at: path))?.changes ?? []
            if status.contains(where: \.isConflicted) {
                return .pausedForConflict
            }
            return .pausedForEdit
        }

        if result.succeeded {
            return .completed
        }

        throw GitError.commandFailed(args: args, exitCode: result.exitCode, stderr: result.stderr)
    }

    static func skipOperation(at path: String, kind: GitOperationKind) async throws {
        let args: [String]
        switch kind {
        case .rebase: args = ["-c", "core.editor=true", "rebase", "--skip"]
        case .cherryPick: args = ["-c", "core.editor=true", "cherry-pick", "--skip"]
        case .revert: args = ["-c", "core.editor=true", "revert", "--skip"]
        case .merge:
            throw GitError.commandFailed(
                args: ["merge", "--skip"],
                exitCode: 1,
                stderr: L10n.t("合并操作不支持跳过。", "Merge does not support skip.")
            )
        }
        try await GitRunner.shared.run(
            args: args,
            in: path,
            extraEnvironment: ["GIT_EDITOR": "true", "EDITOR": "true"]
        )
    }

    private static var staleRebasePlan: BranchActionError {
        BranchActionError(
            "分支、HEAD 或变基基准已变化。请重新打开交互式变基并核对提交。",
            "The branch, HEAD or rebase base changed. Reopen interactive rebase and review the commits."
        )
    }

    private static func rebaseSnapshot(at path: String, baseRef: String?) async throws -> InteractiveRebaseSnapshot {
        // Read both the object ID and the full ref. Detached HEAD reports "HEAD".
        let result = try await GitRunner.shared.run(args: ["rev-parse", "HEAD", "--symbolic-full-name", "HEAD"], in: path)
        let head = result.stdout.split(whereSeparator: \.isNewline)
        guard head.count == 2 else { throw staleRebasePlan }
        var baseCommit: String?
        if let baseRef {
            let base = try await GitRunner.shared.run(
                args: ["rev-parse", "--verify", "--quiet", "--end-of-options", "\(baseRef)^{commit}"],
                in: path, allowFailure: true
            )
            guard base.succeeded else { throw staleRebasePlan }
            baseCommit = base.stdout.trimmingCharacters(in: .newlines)
        }
        return InteractiveRebaseSnapshot(head: String(head[0]), headRef: String(head[1]),
                                         baseRef: baseRef, baseCommit: baseCommit)
    }

    /// Loads linear non-merge commits between `baseRef` and `HEAD`, ordered oldest-first for interactive rebase.
    static func interactiveRebaseCommits(
        at path: String,
        baseRef: String,
        isRoot: Bool = false
    ) async throws -> (snapshot: InteractiveRebaseSnapshot, commits: [GitCommit]) {
        let snapshot = try await rebaseSnapshot(at: path, baseRef: isRoot ? nil : baseRef)
        let format = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        var args = ["log", "--reverse", "--no-merges", "--decorate=full", "--format=\(format)"]
        if let base = snapshot.baseCommit {
            args += ["--right-only", "--cherry-pick", "\(base)...\(snapshot.head)"]
        } else {
            args.append(snapshot.head)
        }

        let result = try await GitRunner.shared.run(args: args, in: path)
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
        return (snapshot, commits)
    }

    static func validateInteractiveRebaseEntries(_ entries: [InteractiveRebaseEntry]) -> String? {
        guard !entries.isEmpty else {
            return L10n.t("没有可供交互式变基的提交。", "There are no commits to rebase.")
        }

        let activeEntries = entries.filter { $0.action != .drop }
        guard let firstActive = activeEntries.first else {
            return L10n.t("请至少保留一条提交（不能全部设置为 Drop）。", "Keep at least one commit (cannot drop all commits).")
        }

        if firstActive.action.meldsIntoPrevious {
            return L10n.t(
                "第一条保留的提交（\(firstActive.commit.shortHash)）不能设置为 Squash 或 Fixup。",
                "The first kept commit (\(firstActive.commit.shortHash)) cannot be Squash or Fixup."
            )
        }

        for entry in entries where entry.action == .reword {
            let trimmed = (entry.customMessage ?? entry.originalFullMessage).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return L10n.t(
                    "提交 \(entry.commit.shortHash) 的 Reword 提交信息不能为空。",
                    "Reword message for commit \(entry.commit.shortHash) cannot be empty."
                )
            }
        }

        return nil
    }

    static func posixSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Generates a deterministic `git-rebase-todo` script grouped by kept commit.
    /// Custom messages for `reword` and `squash` are applied via a single `exec git commit --amend -F ...`
    /// emitted strictly AFTER the entire group's `pick`/`fixup` lines so `exec` never splits a squash chain.
    static func buildInteractiveRebaseScript(
        entries: [InteractiveRebaseEntry],
        tempDir: URL
    ) -> (todoContent: String, messageFiles: [(url: URL, content: String)]) {
        struct RebaseGroup {
            var lead: InteractiveRebaseEntry
            /// Subsequent `.squash`, `.fixup`, or `.drop` entries belonging to this group in original order.
            var followers: [InteractiveRebaseEntry] = []
        }

        var leadingDrops: [InteractiveRebaseEntry] = []
        var groups: [RebaseGroup] = []

        for entry in entries {
            switch entry.action {
            case .pick, .reword, .edit:
                groups.append(RebaseGroup(lead: entry))
            case .squash, .fixup:
                if groups.isEmpty {
                    leadingDrops.append(entry)
                } else {
                    groups[groups.count - 1].followers.append(entry)
                }
            case .drop:
                if groups.isEmpty {
                    leadingDrops.append(entry)
                } else {
                    groups[groups.count - 1].followers.append(entry)
                }
            }
        }

        var todoLines: [String] = []
        var messageFiles: [(url: URL, content: String)] = []

        for entry in leadingDrops {
            todoLines.append("drop \(entry.commit.hash) \(sanitizeTodoSubject(entry.commit.subject))")
        }

        for (groupIdx, group) in groups.enumerated() {
            let lead = group.lead
            let leadSubject = sanitizeTodoSubject(lead.commit.subject)
            let melds = group.followers.filter { $0.action.meldsIntoPrevious }

            let leadHasCustom = (lead.action == .reword) && (lead.effectiveMessage != lead.originalFullMessage || lead.customMessage != nil)
            let squashCustomEntries = melds.filter {
                $0.action == .squash && !($0.customMessage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            let needsCustomAmend = leadHasCustom || !squashCustomEntries.isEmpty

            if !needsCustomAmend {
                let leadCmd = (lead.action == .edit) ? "edit" : "pick"
                todoLines.append("\(leadCmd) \(lead.commit.hash) \(leadSubject)")
                for follower in group.followers {
                    let fSub = sanitizeTodoSubject(follower.commit.subject)
                    todoLines.append("\(follower.action.rawValue) \(follower.commit.hash) \(fSub)")
                }
            } else {
                let finalMessage: String
                if let lastSquashCustom = squashCustomEntries.last?.customMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !lastSquashCustom.isEmpty {
                    finalMessage = lastSquashCustom
                } else {
                    var parts: [String] = [lead.effectiveMessage]
                    for m in melds where m.action == .squash {
                        let mText = m.originalFullMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !mText.isEmpty {
                            parts.append(mText)
                        }
                    }
                    finalMessage = parts.joined(separator: "\n\n")
                }

                let msgURL = tempDir.appendingPathComponent("msg-\(groupIdx).txt")
                messageFiles.append((url: msgURL, content: finalMessage + "\n"))

                let leadCmd = (lead.action == .edit) ? "edit" : "pick"
                todoLines.append("\(leadCmd) \(lead.commit.hash) \(leadSubject)")
                for follower in group.followers {
                    let fSub = sanitizeTodoSubject(follower.commit.subject)
                    if follower.action.meldsIntoPrevious {
                        todoLines.append("fixup \(follower.commit.hash) \(fSub)")
                    } else {
                        todoLines.append("drop \(follower.commit.hash) \(fSub)")
                    }
                }
                let quotedPath = posixSingleQuoted(msgURL.path)
                todoLines.append("exec git commit --amend -F \(quotedPath)")
            }
        }

        return (todoContent: todoLines.joined(separator: "\n") + "\n", messageFiles: messageFiles)
    }

    private static func sanitizeTodoSubject(_ subject: String) -> String {
        subject
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func runInteractiveRebase(
        at path: String,
        plan: InteractiveRebasePlan
    ) async throws -> InteractiveRebaseOutcome {
        if let validationError = validateInteractiveRebaseEntries(plan.entries) {
            throw GitError.commandFailed(args: ["rebase", "-i"], exitCode: 1, stderr: validationError)
        }

        let snapshot = plan.snapshot
        guard try await rebaseSnapshot(at: path, baseRef: snapshot.baseRef) == snapshot else {
            throw staleRebasePlan
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("gitx-irebase-\(UUID().uuidString)", isDirectory: true)
        let isRemote = SSHGitRoute.matches(path)

        let script = buildInteractiveRebaseScript(entries: plan.entries, tempDir: tempDir)
        let todoURL = tempDir.appendingPathComponent("todo.txt")
        let seqEditorURL = tempDir.appendingPathComponent("seq-editor.sh")

        // A hook or another Git process can move refs after the preflight check.
        var checks = [
            "test \"$(git rev-parse HEAD)\" = \(posixSingleQuoted(snapshot.head))",
            "test \"$(git rev-parse --symbolic-full-name HEAD)\" = \(posixSingleQuoted(snapshot.headRef))"
        ]
        if let ref = snapshot.baseRef, let commit = snapshot.baseCommit {
            let revision = posixSingleQuoted(ref + "^{commit}")
            checks.append("test \"$(git rev-parse --verify --quiet --end-of-options \(revision))\" = \(posixSingleQuoted(commit))")
        }
        let seqEditorContent = """
        #!/bin/sh
        \(checks.joined(separator: " &&\n")) ||
        { echo \(posixSingleQuoted(staleRebasePlan.localizedDescription)) >&2; exit 1; }
        cp \(posixSingleQuoted(todoURL.path)) "$1"
        """
        var editor = posixSingleQuoted(seqEditorURL.path)
        if isRemote {
            // Keep the todo self-contained so --continue also works after reconnecting.
            var todo = script.todoContent
            for file in script.messageFiles {
                let encoded = Data(file.content.utf8).base64EncodedString()
                let decode = "python3 -c 'import base64,sys;sys.stdout.buffer.write(base64.b64decode(sys.argv[1]))' "+encoded
                todo = todo.replacingOccurrences(of:"exec git commit --amend -F "+posixSingleQuoted(file.url.path),
                                                 with:"exec "+decode+" | git commit --amend -F -")
            }
            let command = checks.joined(separator:" && ")+" && printf %s "+posixSingleQuoted(todo)+" > \"$1\""
            editor = "sh -c "+posixSingleQuoted(command)+" linvell"
        } else {
            try fm.createDirectory(at:tempDir,withIntermediateDirectories:true)
            try Data(script.todoContent.utf8).write(to:todoURL,options:.atomic)
            for file in script.messageFiles {
                try Data(file.content.utf8).write(to:file.url,options:.atomic)
            }
            try Data(seqEditorContent.utf8).write(to:seqEditorURL,options:.atomic)
            try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:seqEditorURL.path)
        }

        var args = [
            "-c", "rebase.missingCommitsCheck=error",
            "-c", "core.editor=true",
            "rebase", "-i"
        ]
        if plan.autoStash {
            args.append("--autostash")
        }
        args.append(snapshot.baseCommit ?? "--root")

        let result = try await GitRunner.shared.run(
            args: args,
            in: path,
            allowFailure: true,
            extraEnvironment: [
                "GIT_SEQUENCE_EDITOR": editor,
                "GIT_EDITOR": "true",
                "EDITOR": "true"
            ]
        )

        if let op = await currentOperation(at: path), op.kind == .rebase {
            // Keep tempDir alive while rebase is paused so subsequent `exec git commit --amend -F ...` succeeds on --continue.
            let status = (try? await workingChanges(at: path))?.changes ?? []
            if status.contains(where: \.isConflicted) {
                return .pausedForConflict
            }
            return .pausedForEdit
        }

        if !isRemote { try? fm.removeItem(at:tempDir) }

        if result.succeeded {
            return .completed
        }

        throw GitError.commandFailed(args: args, exitCode: result.exitCode, stderr: result.stderr)
    }
}
