import Foundation
import SwiftUI
import Testing
@testable import LinvellGitUI

struct GitTrackingBranchTests {
    @Test(arguments: [true, false])
    func createsBranchWithSelectedUpstream(checkout: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GitXTrackingBranch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let path = directory.path
        let remoteRef = "refs/remotes/origin/feat/demo"
        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
        _ = try await GitRunner.shared.run(args: ["remote", "add", "origin", "."], in: path)
        _ = try await GitRunner.shared.run(args: ["config", "branch.autoSetupMerge", "false"], in: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "GitX Tester")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "tester@example.com")
        _ = try await GitRunner.shared.run(args: ["commit", "--allow-empty", "-m", "remote tip"], in: path)
        _ = try await GitRunner.shared.run(args: ["update-ref", remoteRef, "HEAD"], in: path)
        _ = try await GitRunner.shared.run(args: ["commit", "--allow-empty", "-m", "local tip"], in: path)

        // A local branch with the same shorthand must not override the selected remote ref.
        _ = try await GitRunner.shared.run(args: ["branch", "origin/feat/demo"], in: path)
        let branches = try await GitService.branches(at: path)
        let remote = try #require(branches.first { $0.isRemote && $0.fullRef == remoteRef })
        let source = BranchCreationSource.remote(remote)
        #expect(source.suggestedName == "feat/demo")

        let name = checkout ? source.suggestedName : "custom/demo"
        try await GitService.createBranch(at: path, name: name, source: source, checkout: checkout)

        let updated = try await GitService.branches(at: path)
        let created = try #require(updated.first { $0.fullRef == "refs/heads/\(name)" })
        let upstream = try await GitRunner.shared.run(
            args: ["for-each-ref", "--format=%(upstream)", created.fullRef], in: path
        )
        #expect(upstream.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == remoteRef)
        #expect(created.lastCommitHash == remote.lastCommitHash)
        #expect(updated.first(where: \.isCurrent)?.name == (checkout ? name : "main"))
    }
}

extension GitTrackingBranchTests {
    private func withRepo(_ test: (String) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GitX Branch \(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let path = url.path
        for args in [["init", "-b", "main"], ["config", "user.name", "Tester"],
                     ["config", "user.email", "test@example.invalid"], ["config", "commit.gpgsign", "false"],
                     ["commit", "--allow-empty", "-m", "base"]] {
            try await GitRunner.shared.run(args: args, in: path)
        }
        try await test(path)
    }

    @Test func validatesLiteralNamesAndPrefixCollisions() async throws {
        try await withRepo { path in
            try await GitRunner.shared.run(args: ["branch", "feat/demo"], in: path)
            let branches = try await GitService.branches(at: path)
            for name in ["", "main", "feat", "feat/demo/child", "main/sub", "a..b", "a b", "HEAD", "-x", "@{-1}"] {
                await #expect(throws: BranchActionError.self) {
                    try await GitService.validateBranchName(at: path, name: name, branches: branches)
                }
            }
            try await GitService.validateBranchName(at: path, name: "feat/测试", branches: branches)
        }
    }

    @Test func handlesSlashInRemoteNameAndSkipsSymbolicHead() async throws {
        try await withRepo { path in
            for args in [["remote", "add", "origin", "."], ["remote", "add", "team/fork", "."],
                         ["update-ref", "refs/remotes/team/fork/feat/demo", "HEAD"],
                         ["symbolic-ref", "refs/remotes/team/fork/HEAD", "refs/remotes/team/fork/feat/demo"]] {
                try await GitRunner.shared.run(args: args, in: path)
            }
            let branches = try await GitService.branches(at: path)
            #expect(branches.filter(\.isRemote).count == 1)
            let branch = try #require(branches.first { $0.isRemote })
            #expect(branch.remoteName == "team/fork")
            #expect(BranchCreationSource.remote(branch).suggestedName == "feat/demo")
        }
    }

    @MainActor @Test func failedCreationKeepsSheetOpenAndAllowsRetry() async throws {
        try await withRepo { path in
            let store = AppStore(persistence: RepoStorePersistence(baseDirectory: URL(fileURLWithPath: path).appendingPathComponent("config")))
            let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "Test", path: path), appStore: store)
            model.openCreateBranchSheet()
            let error = await model.createBranch(name: "main", source: .current, checkout: true)
            #expect(error != nil)
            #expect(model.showCreateBranchSheet)
            #expect(!model.isBusy)
            let retry = await model.createBranch(name: "retry", source: .current, checkout: false)
            #expect(retry == nil)
            #expect(model.localBranches.contains { $0.localName == "retry" })
        }
    }
}

extension GitTrackingBranchTests {
    @Test func routesTrackingBranchesByFullRefAndNeverReplacesAnUpstream() async throws {
        try await withRepo { path in
            let git = GitRunner.shared
            for remote in ["origin", "fork"] {
                try await git.run(args: ["remote", "add", remote, "."], in: path)
                try await git.run(args: ["update-ref", "refs/remotes/\(remote)/feature", "HEAD"], in: path)
            }
            let initial = try await GitService.branches(at: path)
            let origin = try #require(initial.first { $0.remoteName == "origin" })
            let fork = try #require(initial.first { $0.remoteName == "fork" })
            func route(_ branches: [GitBranch], _ trees: [String: GitWorktree] = [:]) -> RemoteBranchRoute {
                RemoteBranchRoute.resolve(origin, locals: branches.filter { !$0.isRemote }, worktrees: trees)
            }
            #expect(route(initial) == .create)
            try await git.run(args: ["branch", "feature"], in: path)
            let existing = try await GitService.branches(at: path)
            let feature = try #require(existing.first { $0.name == "feature" })
            #expect(route(existing) == .choose)
            try await GitService.setMissingUpstream(at: path, local: feature, remote: origin)
            await #expect(throws: BranchActionError.self) {
                try await GitService.setMissingUpstream(at: path, local: feature, remote: fork)
            }
            let tracked = try await GitService.branches(at: path)
            let linked = try #require(tracked.first { $0.name == "feature" })
            #expect(linked.upstreamRef == origin.fullRef)
            #expect(route(tracked) == .switchLocal(linked))
            #expect(RemoteBranchRoute.resolve(fork, locals: [linked], worktrees: [:]) == .choose)
            try await git.run(args: ["worktree", "add", "other", "feature"], in: path)
            let trees = try await GitService.worktrees(at: path)
            let other = try #require(trees.first { $0.branch == "feature" })
            #expect(route(tracked, ["feature": other]) == .openWorktree(other))
            try await git.run(args: ["worktree", "remove", "other"], in: path)
            try await git.run(args: ["switch", "--no-guess", "--", "feature"], in: path)
            let active = try await GitService.branches(at: path)
            #expect(route(active) == .current)
            try await GitService.createBranch(at: path, name: "alias", source: .remote(origin), checkout: false)
            let multiple = try await GitService.branches(at: path)
            #expect(route(multiple) == .choose)
        }
    }
}

extension GitTrackingBranchTests {
    @Test func explicitPushTargetsAreIndependentAndStaleChoicesAreRejected() async throws {
        try await withRepo { path in
            let git = GitRunner.shared
            for args in [["init", "--bare", "upstream.git"], ["remote", "add", "team/fork", "upstream.git"],
                         ["push", "-u", "team/fork", "HEAD:refs/heads/feat/demo"],
                         ["commit", "--allow-empty", "-m", "local"]] {
                try await git.run(args: args, in: path)
            }
            let pending = try await GitService.pushChoice(at: path)
            let choice = try #require(pending)
            #expect(choice.upstreamLabel == "team/fork/feat/demo")
            #expect(choice.sameNameLabel == "team/fork/main")
            try await GitService.push(at: path, choice: choice, target: .upstream)
            try await GitService.push(at: path, choice: choice, target: .sameName)
            let refs = try await git.run(args: ["--git-dir=upstream.git", "rev-parse", "refs/heads/main", "refs/heads/feat/demo"], in: path)
            #expect(refs.stdout.split(separator: "\n").map(String.init) == [choice.tip, choice.tip])
            let upstream = try await git.run(args: ["rev-parse", "--symbolic-full-name", "@{u}"], in: path)
            #expect(upstream.stdout.trimmingCharacters(in: .newlines) == "refs/remotes/team/fork/feat/demo")
            try await git.run(args: ["commit", "--allow-empty", "-m", "later"], in: path)
            await #expect(throws: BranchActionError.self) {
                try await GitService.push(at: path, choice: choice, target: .upstream)
            }
            let updated = try await GitService.pushChoice(at: path)
            let next = try #require(updated)
            await #expect(throws: GitError.self) {
                try await GitService.push(at: path, choice: next, target: .sameName)
            }
        }
    }
}

extension GitTrackingBranchTests {
    @Test func sourceSelectionAndTrackingOptOut() async throws {
        try await withRepo { path in
            for args in [["config", "branch.autoSetupMerge", "always"], ["remote", "add", "origin", "."],
                         ["update-ref", "refs/remotes/origin/feat/a", "HEAD"],
                         ["update-ref", "refs/remotes/origin/feat/b", "HEAD"],
                         ["commit", "--allow-empty", "-m", "newer"]] {
                try await GitRunner.shared.run(args: args, in: path)
            }
            let branches = try await GitService.branches(at: path)
            let a = try #require(branches.first { $0.remoteBranchName == "feat/a" })
            let b = try #require(branches.first { $0.remoteBranchName == "feat/b" })
            var draft = BranchDraft(.remote(a))
            #expect(draft.name == "feat/a")
            draft.select(b)
            #expect(draft.name == "feat/b")
            draft.name = "my-work"
            draft.select(a)
            #expect(draft.name == "my-work")
            draft.changeRemote("fork")
            #expect(draft.ref.isEmpty && draft.name == "my-work")
            try await GitService.createBranch(at: path, name: "no-track", source: .remote(a), checkout: false, track: false)
            try await GitService.createBranch(at: path, name: "pinned", source: .commit(a.lastCommitHash), checkout: true)
            let after = try await GitService.branches(at: path)
            let noTrack = try #require(after.first { $0.localName == "no-track" })
            #expect(noTrack.upstreamRef == nil)
            #expect(noTrack.lastCommitHash == a.lastCommitHash)
            #expect(after.first { $0.isCurrent }?.localName == "pinned")
            #expect(after.first { $0.isCurrent }?.lastCommitHash == a.lastCommitHash)
            await #expect(throws: BranchActionError.self) {
                _ = try await GitService.branchStartCommit(at: path, input: "HEAD~1")
            }
        }
    }
}

extension GitTrackingBranchTests {
    @Test func fetchesSelectedTipWithoutPruningAndRejectsDeletedSource() async throws {
        try await withRepo { path in
            let git = GitRunner.shared
            #expect(GitService.lastFetchDate(at: path) == nil)
            for args in [["init", "--bare", "server.git"], ["remote", "add", "team/fork", "server.git"],
                         ["push", "server.git", "HEAD:refs/heads/feat/demo"],
                         ["update-ref", "refs/remotes/team/fork/pr/14", "HEAD"]] {
                try await git.run(args: args, in: path)
            }
            try await GitService.fetchBranchSource(at: path, remote: "team/fork")
            #expect(GitService.lastFetchDate(at: path) != nil)
            let initial = try await GitService.branches(at: path)
            let source = try #require(initial.first { $0.remoteBranchName == "feat/demo" })
            #expect(!BranchDraft(.remote(source)).fetchBeforeCreating)
            try await git.run(args: ["commit", "--allow-empty", "-m", "new tip"], in: path)
            try await git.run(args: ["push", "server.git", "HEAD:refs/heads/feat/demo"], in: path)
            try await GitService.fetchBranchSource(at: path, remote: "team/fork", selected: source)
            let updated = try await GitService.branches(at: path)
            let latest = try #require(updated.first { $0.fullRef == source.fullRef })
            #expect(latest.lastCommitSubject == "new tip")
            #expect(latest.lastCommitHash != source.lastCommitHash)
            #expect(updated.contains { $0.remoteBranchName == "pr/14" })
            try await GitService.createBranch(at: path, name: "test", source: .remote(latest), checkout: false)
            let created = try await GitService.branches(at: path)
            #expect(created.first { $0.fullRef == "refs/heads/test" }?.lastCommitHash == latest.lastCommitHash)
            let server = URL(fileURLWithPath: path).appendingPathComponent("server.git").path
            try await git.run(args: ["update-ref", "-d", "refs/heads/feat/demo"], in: server)
            await #expect(throws: GitError.self) {
                try await GitService.fetchBranchSource(at: path, remote: "team/fork", selected: latest)
            }
        }
    }
}

extension GitTrackingBranchTests {
    @MainActor @Test func checkoutConflictPreservesEditsAndAllowsCreationWithoutSwitching() async throws {
        try await withRepo { path in
            let git = GitRunner.shared
            let file = URL(fileURLWithPath: path).appendingPathComponent("file.txt")
            try "old".write(to: file, atomically: true, encoding: .utf8)
            for args in [["remote", "add", "origin", "."], ["add", "file.txt"], ["commit", "-m", "old"],
                         ["update-ref", "refs/remotes/origin/feature", "HEAD"]] {
                try await git.run(args: args, in: path)
            }
            try "new".write(to: file, atomically: true, encoding: .utf8)
            try await git.run(args: ["commit", "-am", "new"], in: path)
            try "unsaved".write(to: file, atomically: true, encoding: .utf8)

            let store = AppStore(persistence: RepoStorePersistence(baseDirectory: URL(fileURLWithPath: path).appendingPathComponent("config")))
            let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "Test", path: path), appStore: store)
            let branches = try await GitService.branches(at: path)
            let remote = try #require(branches.first { $0.isRemote })
            model.openCreateBranchSheet(from: .remote(remote))
            let failure = await model.createBranch(name: "feature", source: .remote(remote), checkout: true)
            #expect(failure != nil)
            #expect(model.showCreateBranchSheet)
            let retry = await model.createBranch(name: "feature", source: .remote(remote), checkout: false)
            #expect(retry == nil)
            let after = try await GitService.branches(at: path)
            #expect(after.first { $0.isCurrent }?.localName == "main")
            #expect(after.first { $0.fullRef == "refs/heads/feature" }?.upstreamRef == remote.fullRef)
            #expect(try String(contentsOf: file, encoding: .utf8) == "unsaved")
        }
    }

    @MainActor @Test func cancellingPushLeavesRemoteUnchanged() async throws {
        try await withRepo { path in
            let git = GitRunner.shared
            for args in [["init", "--bare", "server.git"], ["remote", "add", "origin", "server.git"],
                         ["push", "-u", "origin", "HEAD:refs/heads/feat/demo"],
                         ["commit", "--allow-empty", "-m", "local"]] {
                try await git.run(args: args, in: path)
            }
            let refs = ["--git-dir=server.git", "for-each-ref", "--format=%(refname) %(objectname)"]
            let before = try await git.run(args: refs, in: path)
            let store = AppStore(persistence: RepoStorePersistence(baseDirectory: URL(fileURLWithPath: path).appendingPathComponent("config")))
            let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "Test", path: path), appStore: store)
            await model.push(tags: true, forceWithLease: true)
            let choice = try #require(model.pendingPush)
            #expect(choice.tags && choice.forceWithLease)
            #expect(!before.stdout.contains(choice.tip))
            model.pendingPush = nil
            let after = try await git.run(args: refs, in: path)
            #expect(before.stdout == after.stdout)
        }
    }

    @MainActor @Test func branchSheetsFitInBothLanguages() async throws {
        try await withRepo { path in
            for args in [["remote", "add", "origin", "."], ["update-ref", "refs/remotes/origin/feat/demo", "HEAD"],
                         ["branch", "--set-upstream-to=origin/feat/demo", "main"]] {
                try await GitRunner.shared.run(args: args, in: path)
            }
            let store = AppStore(persistence: RepoStorePersistence(baseDirectory: URL(fileURLWithPath: path).appendingPathComponent("config")))
            let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "Test", path: path), appStore: store)
            model.branches = try await GitService.branches(at: path)
            model.remotes = try await GitService.remotes(at: path)
            let remote = try #require(model.branches.first { $0.isRemote })
            let pending = try await GitService.pushChoice(at: path)
            let choice = try #require(pending)
            for lang in AppLanguage.allCases {
                let push = NSHostingView(rootView: BranchPushSheet(model: model, choice: choice).environment(\.appLanguage, lang))
                let size = push.fittingSize
                #expect(size.width == 460)
                #expect((180...650).contains(size.height))
                for source in [BranchCreationSource.current, .remote(remote), .commit(choice.tip)] {
                    model.openCreateBranchSheet(from: source)
                    let sheet = NSHostingView(rootView: CreateBranchSheet(model: model).environment(\.appLanguage, lang))
                    let layout = sheet.fittingSize
                    #expect(layout.width == 492)
                    #expect((180...650).contains(layout.height))
                }
            }
        }
    }
}
