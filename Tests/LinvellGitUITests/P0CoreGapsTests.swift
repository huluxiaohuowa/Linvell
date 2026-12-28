import Foundation
import Testing
@testable import LinvellGitUI

struct P0DiffSideBySideAndLinesTests {
    @Test func pairsContextAdditionsDeletionsUnevenBlocksAndNoNewlineMeta() {
        let diff = """
        diff --git a/demo.txt b/demo.txt
        --- a/demo.txt
        +++ b/demo.txt
        @@ -1,6 +1,5 @@
         keep1
        -del1
        -del2
        -del3
        +add1
         keep2
        +onlyAdd
         tail
        \\ No newline at end of file
        """
        let files = DiffParser.parse(diffText: diff)
        #expect(files.count == 1)
        let hunk = files[0].hunks[0]
        let rows = DiffParser.buildSideBySideRows(for: hunk)

        // keep1 | (del1, add1) | (del2, nil) | (del3, nil) | keep2 | (nil, onlyAdd) | tail | meta
        #expect(rows.count == 8)

        #expect(rows[0].left?.kind == .context && rows[0].right?.kind == .context)
        #expect(rows[1].left?.content == "del1" && rows[1].right?.content == "add1")
        #expect(rows[1].selectableChangeLineIDs.count == 2)
        #expect(rows[2].left?.content == "del2" && rows[2].right == nil)
        #expect(rows[3].left?.content == "del3" && rows[3].right == nil)
        #expect(rows[4].left?.content == "keep2" && rows[4].right?.content == "keep2")
        #expect(rows[5].left == nil && rows[5].right?.content == "onlyAdd")
        #expect(rows[6].left?.content == "tail" && rows[6].right?.content == "tail")
        #expect(rows[7].left?.kind == .meta && rows[7].right?.kind == .meta)
    }

    @Test func returnsNilPatchWhenOnlyContextLinesAreSelected() {
        let diff = """
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1,3 +1,4 @@
         one
        +two
         three
         four
        """
        let file = DiffParser.parse(diffText: diff)[0]
        let contextIDs = Set(file.hunks[0].lines.filter { $0.kind == .context }.map(\.id))
        #expect(DiffParser.buildLinesPatch(file: file, selectedLineIDs: contextIDs, action: .stage) == nil)
        #expect(DiffParser.buildLinesPatch(file: file, selectedLineIDs: contextIDs, action: .unstage) == nil)
        #expect(DiffParser.buildLinesPatch(file: file, selectedLineIDs: contextIDs, action: .discard) == nil)
    }
}

struct P0LineStagingIntegrationTests {
    private func makeRepo() async throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXP0Lines-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: root.path)
        try await GitService.writeLocalConfig(at: root.path, key: "user.name", value: "Tester")
        try await GitService.writeLocalConfig(at: root.path, key: "user.email", value: "tester@example.com")
        return root
    }

    @Test func stageUnstageAndDiscardSelectedLinesWithinSingleAndMultipleHunks() async throws {
        let root = try await makeRepo()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path
        let fileURL = root.appendingPathComponent("sample.txt")

        let baseLines = (1...25).map { "line \($0)" }
        try (baseLines.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "chore: base")

        // Modify two separate hunks (near line 2 and near line 22)
        var modified = baseLines
        modified[1] = "line 2 edited"
        modified.insert("line 2 extra", at: 2)
        modified[22] = "line 22 edited"
        modified.insert("line 22 extra", at: 23)
        try (modified.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)

        let unstaged = GitFileChange(
            path: "sample.txt",
            oldPath: nil,
            indexKind: nil,
            workTreeKind: .modified,
            isStaged: false,
            isUnstaged: true,
            isUntracked: false,
            isConflicted: false
        )
        let diffs1 = try await GitService.diff(at: path, file: unstaged, staged: false)
        #expect(diffs1.count == 1)
        #expect(diffs1[0].hunks.count == 2)

        // Stage ONLY "line 2 extra" (from hunk 1) and "line 22 extra" (from hunk 2) across hunks
        let hunk1Add = diffs1[0].hunks[0].lines.first { $0.kind == .addition && $0.content == "line 2 extra" }!
        let hunk2Add = diffs1[0].hunks[1].lines.first { $0.kind == .addition && $0.content == "line 22 extra" }!
        try await GitService.stageLines(at: path, file: diffs1[0], selectedLineIDs: [hunk1Add.id, hunk2Add.id])

        let stagedRaw = try await GitRunner.shared.run(args: ["diff", "--cached"], in: path).stdout
        #expect(stagedRaw.contains("+line 2 extra"))
        #expect(stagedRaw.contains("+line 22 extra"))
        #expect(!stagedRaw.contains("+line 2 edited"))
        #expect(!stagedRaw.contains("+line 22 edited"))

        // Unstage ONLY "line 22 extra"
        let stagedDiffs = try await GitService.diff(at: path, file: unstaged, staged: true)
        let stagedHunk2Add = stagedDiffs[0].hunks.flatMap(\.lines).first { $0.kind == .addition && $0.content == "line 22 extra" }!
        try await GitService.unstageLines(at: path, file: stagedDiffs[0], selectedLineIDs: [stagedHunk2Add.id])

        let stagedRawAfter = try await GitRunner.shared.run(args: ["diff", "--cached"], in: path).stdout
        #expect(stagedRawAfter.contains("+line 2 extra"))
        #expect(!stagedRawAfter.contains("+line 22 extra"))

        // Discard ONLY "line 22 extra" from working tree
        let diffsAfter = try await GitService.diff(at: path, file: unstaged, staged: false)
        let discardTarget = diffsAfter[0].hunks.flatMap(\.lines).first { $0.kind == .addition && $0.content == "line 22 extra" }!
        try await GitService.discardLines(at: path, file: diffsAfter[0], selectedLineIDs: [discardTarget.id])

        let diskText = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(!diskText.contains("line 22 extra"))
        #expect(diskText.contains("line 22 edited"))
        #expect(diskText.contains("line 2 extra"))
    }
}

struct P0ReflogTests {
    @Test func parsesReflogTimestampsSelectorsAndActionKinds() {
        let raw = [
            "1111111111111111111111111111111111111111\u{1f}1111111\u{1f}HEAD@{1735112000}\u{1f}reset: moving to HEAD~1\u{1f}feat: first\u{1f}Alice\u{1f}1735110000\u{1f}HEAD -> refs/heads/main\u{1e}",
            "2222222222222222222222222222222222222222\u{1f}2222222\u{1f}HEAD@{1735111500}\u{1f}commit (amend): fix typo\u{1f}fix typo\u{1f}Bob\u{1f}1735111400\u{1f}\u{1e}",
            "3333333333333333333333333333333333333333\u{1f}3333333\u{1f}HEAD@{1735111000}\u{1f}rebase (finish): returning to refs/heads/main\u{1f}chore: rebased\u{1f}Alice\u{1f}1735110900\u{1f}\u{1e}"
        ].joined()

        let entries = GitService.parseReflogOutput(raw, ref: "HEAD", baseIndex: 2)
        #expect(entries.count == 3)
        #expect(entries[0].selector == "HEAD@{2}")
        #expect(entries[0].actionKind == .reset)
        #expect(entries[0].actionDate == Date(timeIntervalSince1970: 1735112000))
        #expect(entries[0].detailText == "moving to HEAD~1")
        #expect(entries[1].actionKind == .amend)
        #expect(entries[2].actionKind == .rebase)
    }

    @Test func recoversOrphanedCommitAfterHardResetIntoNewBranch() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXP0Reflog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path

        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "Recoverer")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "rec@example.com")

        let fileURL = root.appendingPathComponent("work.txt")
        try "v1\n".write(to: fileURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: commit A")
        let hashA = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        try "v2-precious\n".write(to: fileURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: commit B")
        let hashB = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Hard reset back to A, making B unreachable from main
        _ = try await GitRunner.shared.run(args: ["reset", "--hard", hashA], in: path)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "v1\n")

        let entries = try await GitService.reflog(at: path, ref: "HEAD", limit: 20)
        #expect(entries.first?.actionKind == .reset)
        guard let lostEntry = entries.first(where: { $0.hash == hashB }) else {
            Issue.record("Expected lost commit B in HEAD reflog")
            return
        }

        try await GitService.recoverCommitAsBranch(
            at: path,
            branchName: "recover/lost-b",
            commitHash: lostEntry.hash,
            checkout: true
        )

        let headAfter = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(headAfter == hashB)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "v2-precious\n")
    }
}

struct P0InteractiveRebaseTests {
    private func fakeCommit(_ id: String, subject: String) -> GitCommit {
        GitCommit(
            hash: id,
            shortHash: String(id.prefix(7)),
            parents: [],
            authorName: "Tester",
            authorEmail: "t@example.com",
            authorDate: Date(timeIntervalSince1970: 1735110000),
            subject: subject,
            body: "",
            refs: []
        )
    }

    @Test func validatesEntriesAndGroupsExecStrictlyAfterSquashChain() {
        let c1 = fakeCommit("aaaaaaa1111111", subject: "one")
        let c2 = fakeCommit("bbbbbbb2222222", subject: "two")
        let c3 = fakeCommit("ccccccc3333333", subject: "three")

        // Reject first active commit as squash
        let badFirst = [
            InteractiveRebaseEntry(commit: c1, action: .drop),
            InteractiveRebaseEntry(commit: c2, action: .squash)
        ]
        #expect(GitService.validateInteractiveRebaseEntries(badFirst) != nil)

        // Reject empty reword message
        let badReword = [
            InteractiveRebaseEntry(commit: c1, action: .reword, customMessage: "   \n ")
        ]
        #expect(GitService.validateInteractiveRebaseEntries(badReword) != nil)

        // Reword + squash + fixup must NOT place exec between pick and fixup
        let tempDir = URL(fileURLWithPath: "/tmp/gitx test's dir")
        let plan = [
            InteractiveRebaseEntry(commit: c1, action: .reword, customMessage: "new one"),
            InteractiveRebaseEntry(commit: c2, action: .squash),
            InteractiveRebaseEntry(commit: c3, action: .fixup)
        ]
        #expect(GitService.validateInteractiveRebaseEntries(plan) == nil)
        let script = GitService.buildInteractiveRebaseScript(entries: plan, tempDir: tempDir)
        let lines = script.todoContent.split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines[0].hasPrefix("pick \(c1.hash)"))
        #expect(lines[1].hasPrefix("fixup \(c2.hash)"))
        #expect(lines[2].hasPrefix("fixup \(c3.hash)"))
        #expect(lines[3].hasPrefix("exec git commit --amend -F '"))
        #expect(script.messageFiles.count == 1)
        #expect(script.messageFiles[0].content.contains("new one"))
        #expect(script.messageFiles[0].content.contains("two"))
        #expect(!script.messageFiles[0].content.contains("three"))
    }

    @Test(arguments: ["commit", "branch", "detach", "move-base", "delete-base", "root", "hook"])
    func rejectsStaleRebaseWithoutChangingRepository(_ change: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        @discardableResult func git(_ args: String...) async throws -> String {
            try await GitRunner.shared.run(args: args, in: root.path).stdout
        }
        try await git("init", "-b", "main")
        try await git("config", "user.name", "Test")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("commit", "--allow-empty", "-m", "base")
        try await git("branch", "base")
        try await git("commit", "--allow-empty", "-m", "feature")
        let loaded = try await GitService.interactiveRebaseCommits(
            at: root.path, baseRef: "base", isRoot: change == "root"
        )
        let plan = InteractiveRebasePlan(snapshot: loaded.snapshot, entries: loaded.commits.map {
            InteractiveRebaseEntry(commit: $0, action: .reword, customMessage: "changed")
        }, autoStash: true)
        if change == "hook" {
            try await git("config", "core.hooksPath", ".git/hooks")
            let hook = root.appendingPathComponent(".git/hooks/pre-rebase")
            try "#!/bin/sh\ngit branch -f base HEAD\n".write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
            await #expect(throws: GitError.self) {
                try await GitService.runInteractiveRebase(at: root.path, plan: plan)
            }
            #expect(try await git("rev-parse", "base") == loaded.snapshot.head + "\n")
            #expect(try await git("rev-parse", "HEAD") == loaded.snapshot.head + "\n")
            #expect(GitService.operationInProgress(at: root.path) == nil)
            return
        }
        switch change {
        case "branch": try await git("switch", "-c", "other")
        case "detach": try await git("switch", "--detach")
        case "move-base": try await git("branch", "-f", "base", "HEAD")
        case "delete-base": try await git("branch", "-D", "base")
        default: try await git("commit", "--allow-empty", "-m", "external")
        }
        let file = root.appendingPathComponent("draft.txt")
        try "staged".write(to: file, atomically: true, encoding: .utf8)
        try await git("add", "draft.txt")
        try "unstaged".write(to: file, atomically: true, encoding: .utf8)
        let before = try await git("status", "--porcelain=v2", "--branch")
        await #expect(throws: BranchActionError.self) {
            try await GitService.runInteractiveRebase(at: root.path, plan: plan)
        }
        #expect(try await git("status", "--porcelain=v2", "--branch") == before)
        #expect(try await git("show", ":draft.txt") == "staged")
        #expect(try String(contentsOf: file, encoding: .utf8) == "unstaged")
        #expect(GitService.operationInProgress(at: root.path) == nil)
    }

    @Test func executesReorderRewordSquashFixupDropAndEditPauseEndToEnd() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXP0IRebase-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path

        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "Rebaser")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "rebase@example.com")

        // Base commit
        try "base\n".write(to: root.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "chore: base")
        let baseHash = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // 4 independent files so reordering never conflicts
        for (file, msg) in [
            ("f1.txt", "feat: one"),
            ("f2.txt", "feat: two"),
            ("f3.txt", "feat: three"),
            ("f4.txt", "chore: drop me")
        ] {
            try "\(msg)\n".write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
            try await GitService.stageAll(at: path)
            try await GitService.commit(at: path, message: msg)
        }

        let (snapshot, loaded) = try await GitService.interactiveRebaseCommits(at: path, baseRef: baseHash)
        #expect(loaded.count == 4)

        // Plan: [three (reword), one (pick), two (squash -> merged into one), drop me (drop)]
        let planEntries = [
            InteractiveRebaseEntry(commit: loaded[2], action: .reword, customMessage: "feat: three reworded"),
            InteractiveRebaseEntry(commit: loaded[0], action: .pick),
            InteractiveRebaseEntry(commit: loaded[1], action: .squash),
            InteractiveRebaseEntry(commit: loaded[3], action: .drop)
        ]
        let plan = InteractiveRebasePlan(
            snapshot: snapshot,
            entries: planEntries,
            autoStash: false
        )
        let outcome = try await GitService.runInteractiveRebase(at: path, plan: plan)
        #expect(outcome == .completed)

        let logSubjects = try await GitRunner.shared.run(args: ["log", "--format=%s", "\(baseHash)..HEAD"], in: path)
            .stdout.split(separator: "\n").map(String.init)
        #expect(logSubjects.count == 2)
        #expect(logSubjects[0] == "feat: one")
        #expect(logSubjects[1] == "feat: three reworded")

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: root.appendingPathComponent("f1.txt").path))
        #expect(fm.fileExists(atPath: root.appendingPathComponent("f2.txt").path))
        #expect(fm.fileExists(atPath: root.appendingPathComponent("f3.txt").path))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("f4.txt").path))

        // Scenario B: edit pause & continue
        let (snapshot2, loaded2) = try await GitService.interactiveRebaseCommits(at: path, baseRef: baseHash)
        let editPlan = InteractiveRebasePlan(
            snapshot: snapshot2,
            entries: [
                InteractiveRebaseEntry(commit: loaded2[0], action: .edit),
                InteractiveRebaseEntry(commit: loaded2[1], action: .pick)
            ],
            autoStash: false
        )
        let editOutcome = try await GitService.runInteractiveRebase(at: path, plan: editPlan)
        #expect(editOutcome == .pausedForEdit)
        let op = GitService.operationInProgress(at: path)
        #expect(op?.kind == .rebase)
        #expect(op?.isPausedForEdit == true)

        try "edited during pause\n".write(to: root.appendingPathComponent("f3.txt"), atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.continueOperation(at: path, kind: .rebase)
        #expect(GitService.operationInProgress(at: path) == nil)
        #expect(try String(contentsOf: root.appendingPathComponent("f3.txt"), encoding: .utf8) == "edited during pause\n")

        // Scenario C: standalone rebase onto another branch
        _ = try await GitRunner.shared.run(args: ["checkout", "-b", "other", baseHash], in: path)
        try "from other\n".write(to: root.appendingPathComponent("other.txt"), atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: other branch")

        _ = try await GitRunner.shared.run(args: ["checkout", "main"], in: path)
        let rebaseOutcome = try await GitService.rebase(at: path, onto: "other", autoStash: false)
        #expect(rebaseOutcome == .completed)
        #expect(fm.fileExists(atPath: root.appendingPathComponent("other.txt").path))
    }
}
