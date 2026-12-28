import Foundation
import Testing
@testable import LinvellGitUI

struct ChangelistCommitTests {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("GitX-commit-\(UUID().uuidString)")
    private var path: String { root.appendingPathComponent("repo").path }

    @discardableResult
    private func git(_ args: String...) async throws -> String {
        try await GitRunner.shared.run(args: args, in: path).stdout
    }

    private func write(_ name: String, _ text: String) throws {
        let url = URL(fileURLWithPath: path).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func prepare() async throws {
        try write("old", "base")
        try await git("init", "-b", "main")
        try await git("config", "user.name", "Tester")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgsign", "false")
        try await git("config", "core.hooksPath", ".git/isolated-hooks")
        try await git("config", "status.renames", "true")
        try await git("add", "old")
        try await git("commit", "-m", "base")
    }

    @Test func reusedAndProtectedRenamePaths() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try await git("mv", "old", "new")
        try write("old", "private")
        let status = try await GitService.workingChanges(at: path)
        let rename = try #require(status.changes.first { $0.oldPath == "old" })
        await #expect(throws: GitError.self) {
            try await GitService.commitSelectedFiles(at: path, files: [rename], message: "rename")
        }
        #expect(try await git("show", "HEAD:old") == "base")
        #expect(try await git("show", ":new") == "base")
        #expect(try String(contentsOfFile: path + "/old", encoding: .utf8) == "private")
        try FileManager.default.removeItem(atPath: path + "/old")
        for protected in ["old", "new"] {
            await #expect(throws: GitError.self) {
                try await GitService.commitSelectedFiles(
                    at: path, files: [rename], message: "rename", protectedPaths: [protected]
                )
            }
        }
        try await GitService.commitSelectedFiles(at: path, files: [rename], message: "rename")
        #expect(try await git("ls-tree", "--name-only", "HEAD") == "new\n")
    }

    @Test func expandedDirectoryAndRememberedProtection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try write("dir/[1].txt", "picked")
        let shown = await GitService.workspaceSnapshot(at: path)
        #expect(shown.changes.map(\.path) == ["dir/[1].txt"])
        var lists = RepoChangeListState.initialDefault()
        lists.lists.append(ChangeList(name: "feature", filePaths: ["dir/"]))
        lists = ChangeListReconciler.reconcile(state: lists, currentChanges: shown.changes)
        #expect(lists.lists.last?.filePaths == ["dir/[1].txt"])
        lists.lists.append(ChangeList(name: "private", isExcludedFromCommit: true, filePaths: ["dir/"]))
        let updated = ChangeListReconciler.reconcile(state: lists, currentChanges: shown.changes)
        #expect(updated.lists.last?.filePaths.contains("dir/[1].txt") == true)
        #expect(updated.lists[1].filePaths.isEmpty)
        await #expect(throws: GitError.self) {
            try await GitService.commitSelectedFiles(
                at: path, files: shown.changes, message: "protected", protectedPaths: ["dir/"]
            )
        }
        try write("dir/1.txt", "unseen")
        try await GitService.commitSelectedFiles(
            at: path, files: shown.changes, message: "explicit", expected: shown.summary
        )
        #expect(try await git("diff", "--name-only", "HEAD^", "HEAD") == "dir/[1].txt\n")
        #expect(try await git("status", "--short") == "?? dir/1.txt\n")
    }

    @Test(arguments: ["branch", "head", "restage", "ignored"])
    func staleSelection(_ reason: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try write("a", "chosen")
        try write("b", "selected")
        if reason == "restage" { try await git("add", "b") }
        let shown = await GitService.workspaceSnapshot(at: path)
        switch reason {
        case "branch": try await git("switch", "-c", "another")
        case "head": try await git("commit", "--allow-empty", "-m", "external")
        case "restage":
            try write("b", "updated")
            try await git("add", "b")
        default: try write(".gitignore", "b\n")
        }
        let before = try await git("status", "--porcelain=v2", "--branch")
        await #expect(throws: GitError.self) {
            try await GitService.commitSelectedFiles(
                at: path, files: shown.changes, message: "outdated", expected: shown.summary
            )
        }
        #expect(try await git("status", "--porcelain=v2", "--branch") == before)
    }

    @Test func partialAddFailureClearsOnlyNewIntents() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try write("existing", "already pending")
        try await git("add", "-N", "--", "existing")
        try write("a", "chosen")
        try write("b", "ignored")
        try write(".gitignore", "b\n")
        let before = try await git("status", "--porcelain=v2", "--branch")
        // Simulate an ignore rule changing after the status check but before add.
        await #expect(throws: GitError.self) {
            try await GitService.withCommitIntents(at: path, untrackedPaths: ["a", "b"]) {
                Issue.record("Commit must not run if add fails")
            }
        }
        #expect(try await git("status", "--porcelain=v2", "--branch") == before)
    }

    @Test func cleanupPreservesRealStagingAndDeletedFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try write("a", "real")
        try write("b", "temporary")
        await #expect(throws: GitError.self) {
            try await GitService.withCommitIntents(at: path, untrackedPaths: ["a", "b"]) {
                try await git("add", "--", "a")
                try FileManager.default.removeItem(atPath: path + "/b")
                throw GitError.cancelled
            }
        }
        #expect(try await git("show", ":a") == "real")
        #expect(try await git("status", "--short") == "A  a\n")
    }

    @Test @MainActor func hookFailurePreservesDraftAndSelection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await prepare()
        try write("chosen", "selected")
        try write("other", "staged")
        try await git("add", "other")
        try write("other", "working")
        try write(".git/isolated-hooks/pre-commit", "#!/bin/sh\necho edited > old\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path + "/.git/isolated-hooks/pre-commit")
        let store = AppStore(persistence: RepoStorePersistence(baseDirectory: root.appendingPathComponent("store")))
        store.setChangesViewMode(.changelists)
        let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "Test", path: path), appStore: store)
        defer { model.stopWatching() }
        await model.refreshStatusAndChanges()
        model.selectOnlyFilesForCommit(["chosen"])
        model.pushAfterCommit = false
        model.commitSummary = "test"
        model.commitBody = "draft"
        await model.submitCommit()
        #expect(model.errorMessage != nil)
        #expect(model.commitSummary == "test" && model.commitBody == "draft")
        #expect(model.selectedCommitPaths == ["chosen"])
        #expect(model.changes.contains { $0.path == "old" })
        #expect(model.changes.contains { $0.path == "chosen" && $0.isUntracked })
        #expect(try await git("show", ":other") == "staged")
        try await git("config", "core.hooksPath", ".git/disabled")
        await model.submitCommit()
        #expect(model.errorMessage == nil)
        #expect(try await git("diff", "--name-only", "HEAD^", "HEAD") == "chosen\n")
    }
}
