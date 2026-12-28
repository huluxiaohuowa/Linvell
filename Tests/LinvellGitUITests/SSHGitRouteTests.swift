import XCTest
@testable import LinvellCore
@testable import LinvellGitUI

final class SSHGitRouteTests:XCTestCase {
    func testScopedWorktreePathsAndRawInput() async throws {
        let remote = try SSHRemote(host:"fixture")
        let root = "/same path/checkout"
        let repository = GitRepository(directory:root,remote:remote) { path,args,data,_ in
            XCTAssertEqual(path,root)
            XCTAssertEqual(args,["worktree","move","/old","/new"])
            XCTAssertEqual(data,Data([0,13,10]))
            return "ok\0"
        }
        let route = SSHGitRoute(repository,remote:remote)
        let other = SSHGitRoute(repository,remote:remote)
        XCTAssertNotEqual(route.wrap(root),other.wrap(root))
        let worktrees = GitService.parseWorktreeListPorcelain("worktree "+root+"\0HEAD abc\0\0worktree /old\0HEAD xyz\0\0",currentRepoPath:route.wrap(root))
        XCTAssertEqual(worktrees.map(\.path),[route.wrap(root),route.wrap("/old")])
        XCTAssertTrue(worktrees.first?.isCurrent == true)
        let result = try await GitRunner.shared.run(args:["worktree","move",route.wrap("/old"),route.wrap("/new")],in:route.wrap(root),stdinData:Data([0,13,10]))
        XCTAssertEqual(result.stdout,"ok\0")
        XCTAssertFalse(SSHGitRoute.matches(root))
    }

    func testSSHWorkingTree() async throws {
        guard let config = ProcessInfo.processInfo.environment["LINVELL_TEST_SSH_PROXY_CONFIG"] else { throw XCTSkip("Requires an isolated SSH stdio fixture on the same machine") }
        let remote = try SSHRemote(host:"linvell-fixture",configurationFile:config)
        let root = URL(fileURLWithPath:config).deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent("Git '测试 "+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let repo = GitRepository(remote:remote,directory:root.path)
        let route = SSHGitRoute(repo,remote:remote)
        let path = route.wrap(root.path)
        func run(_ args:String...) async throws {
            try await GitRunner.shared.run(args:args,in:path)
        }
        try await run("init","-b","main")
        try await run("config","user.name","Linvell")
        try await run("config","user.email","fixture@example.invalid")
        try await run("config","commit.gpgsign","false")
        let name = "file [1].bin"
        let url = URL(fileURLWithPath:path).appendingPathComponent(name)
        let bytes = Data([0,255,13,10,32])
        try await route.save(bytes,at:url,root:path)
        XCTAssertEqual(try SSHGitRoute.fileData(url,root:path),bytes)
        let snapshot = await GitService.workspaceSnapshot(at:path)
        XCTAssertEqual(snapshot.changes.first?.path,name)
        try await run("add","--",name)
        try await run("commit","-m","Initial")
        let raw = try await GitRunner.shared.runRawData(args:["show","HEAD:"+name],in:path)
        XCTAssertEqual(raw.stdoutData,bytes)
        try await route.save(Data("changed".utf8),at:url,root:path)
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent(name)),Data("changed".utf8))
        let hashed = try await GitRunner.shared.run(args:["hash-object","--stdin"],in:path,stdinData:bytes)
        let expected = try await GitRunner.shared.run(args:["rev-parse","HEAD:"+name],in:path)
        XCTAssertEqual(hashed.stdout,expected.stdout)
        let failed = try await GitRunner.shared.run(args:["show","HEAD:no-such-file"],in:path,allowFailure:true)
        XCTAssertFalse(failed.succeeded)
        XCTAssertTrue(failed.stdout.isEmpty)
        XCTAssertFalse(failed.stderr.isEmpty)
        let tree = path+"/tree"
        try await run("worktree","add","-b","topic",tree)
        let worktrees = try await GitService.worktrees(at:path)
        XCTAssertEqual(worktrees.last?.path,tree)
        try await GitService.removeWorktree(at:path,worktreePath:tree)
        try await run("add","--",name)
        try await run("commit","-m","Second")
        let (base,commits) = try await GitService.interactiveRebaseCommits(at:path,baseRef:"HEAD~1")
        let entry = InteractiveRebaseEntry(commit:try XCTUnwrap(commits.first),action:.reword,customMessage:"SSH '重写'")
        let plan = InteractiveRebasePlan(snapshot:base,entries:[entry],autoStash:false)
        let outcome = try await GitService.runInteractiveRebase(at:path,plan:plan)
        XCTAssertEqual(outcome,.completed)
        let log = try await GitRunner.shared.run(args:["log","-1","--format=%s"],in:path)
        XCTAssertEqual(log.stdout.trimmingCharacters(in:.newlines),"SSH '重写'")
        let state = try remote.request("git-state",path:root.path)
        XCTAssertEqual(state.fileStates,[:])
        XCTAssertTrue(GitCommandJournal.shared.entries(for:repo.journalScope).count > 0)
    }
}
