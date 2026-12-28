import XCTest
import AppKit
@testable import Linvell
@testable import LinvellCore

final class RemoteGitRoutingTests: XCTestCase {
    @MainActor func testGitButtonUsesRemoteRepositoryWithoutOpeningFolderPicker() throws {
        _ = NSApplication.shared
        let workspace = WorkspaceController()
        defer { workspace.window?.orderOut(nil); workspace.recoveryTimer?.invalidate() }
        workspace.remoteConnection = try SSHRemote(host:"example"); workspace.remoteDirectory = "/example/project"
        workspace.gitRepositoryFactory = { remote,path in
            GitRepository(directory:path,remote:remote) { path,args,_,_ in
                if args.first == "rev-parse" { return path+"\n" }
                if args.first == "status" { return " M source.swift\0" }
                if args.first == "branch" { return "main\n" }
                if args.first == "log" { return String(repeating:"a",count:40)+"\0\0Demo\0demo@example.invalid\02026-10-28\0Initial commit\0HEAD -> main\0Initial commit\n\nRemote body\0\n" }
                if args.first == "show" { return "diff --git a/source.swift b/source.swift\n+fixture\n" }
                return ""
            }
        }
        workspace.gitWorkspace()
        let git = try XCTUnwrap(workspace.editors.arrangedSubviews.first as? GitWorkspace)
        XCTAssertEqual(git.repository.remote?.host,"example")
        XCTAssertNil(workspace.remoteFolderPicker); XCTAssertNil(workspace.window?.attachedSheet)
        XCTAssertEqual(workspace.activeActivity,2)
        let host = try XCTUnwrap(workspace.displayedGitHost)
        defer { git.shutdown() }
        XCTAssertEqual(host.selectedPath,"/example/project")
        XCTAssertEqual(workspace.reviewScope?.host,"example")
        XCTAssertEqual(workspace.sidebarKind,"git")
        host.openRepositoryPath("/example/project/child")
        XCTAssertEqual(workspace.gitContext(for:host)?.repository.remote?.host,"example")
        XCTAssertEqual(workspace.gitContext(for:host)?.repository.directory,"/example/project/child")
        host.openRepositoryPath("/example/project")
        XCTAssertTrue(workspace.gitContext(for:host) === git)
        host.invoke("reviewHunks")
        XCTAssertEqual(host.activePanel,.review)
        let deadline = Date().addingTimeInterval(5)
        while git.changes.isEmpty,Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(git.changes.first?.path,"source.swift")
        XCTAssertEqual(git.commits.first?.subject,"Initial commit")
        XCTAssertTrue(git.commits.first?.message.contains("Remote body") == true)
    }
}
