import AppKit
import XCTest
import LinvellCore
@testable import Linvell

final class EditorExpansionTests: XCTestCase {
    func testTerminalGroupsSplitAndTeardown() throws {
        _ = NSApplication.shared
        let workspace = WorkspaceController()
        defer { workspace.terminateTerminal(); workspace.recoveryTimer?.invalidate(); workspace.window?.orderOut(nil) }
        workspace.toggleTerminal()
        XCTAssertEqual(workspace.terminalGroups.count,1)
        workspace.splitShell()
        XCTAssertEqual(workspace.terminalGroups.first?.arrangedSubviews.count,2)
        workspace.newShell()
        XCTAssertEqual(workspace.terminalGroups.count,2)
        XCTAssertEqual(workspace.terminalGroups.first?.arrangedSubviews.count,2)
        workspace.terminateTerminal()
        XCTAssertNil(workspace.terminal)
        XCTAssertTrue(workspace.terminalGroups.isEmpty)
    }
    func testFocusAndStickyHeading() throws {
        _ = NSApplication.shared
        let workspace = WorkspaceController()
        defer { workspace.recoveryTimer?.invalidate(); workspace.window?.orderOut(nil) }
        let hidden = workspace.sidebar.isHidden
        workspace.toggleFocusMode()
        workspace.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(workspace.sidebar.isHidden)
        workspace.toggleFocusMode()
        XCTAssertEqual(workspace.sidebar.isHidden,hidden)
        let scopes = StickyScope.collect("# Hello\n\n```\n# not a title\n```\n\n## Two\nMore\n",analysis:SourceAnalysis(),path:"a.md")
        XCTAssertEqual(scopes.map(\.row),[0,6])
    }
    func testRunProfileAndMarkdownGuard() throws {
        let item = RunProfile(name:"test",command:"printf '%s' \"$FLAG\"",directory:"/tmp",environment:"FLAG=a b")
        let result = try ToolCommand.run(URL(fileURLWithPath:"/bin/sh"),arguments:["-c",item.invocation()],directory:nil)
        XCTAssertEqual(result.output,"a b")
        let body: [String:Any] = ["start":0,"length":3,"revision":1,"before":"a","after":"b"]
        XCTAssertNil(MarkdownTools.edit(body,text:"abc",revision:2))
        XCTAssertNil(MarkdownTools.edit(body,text:"aaa",revision:1))
    }
    func testPagedAndHexWindowLifecycle() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating:65,count:300000).write(to:url)
        defer { try? FileManager.default.removeItem(at:url) }
        XCTAssertTrue(PagedFile.needsPaging(url))
        for hex in [false,true] {
            let panel = try PagedWindow(file:PagedFile(url:url),hex:hex)
            panel.window?.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(panel.mayClose())
            panel.close()
        }
    }
}
