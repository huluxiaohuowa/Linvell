import XCTest
import AppKit
@testable import Linvell
@testable import LinvellCore

final class WorkspaceUpgradeTests: XCTestCase {
    func testImportOnlyReadsCompatibleKeysAndJSONC() throws {
        var plan = CodeImport()
        try plan.read(Data("""
        { // editor
          "editor.fontSize":17, "editor.tabSize":4, "editor.wordWrap":"on",
          "terminal.integrated.env.osx":{"X":"ignored"}, "editor.insertSpaces":true,
        }
        """.utf8),name:"settings")
        XCTAssertEqual(plan.values.count,4)
        XCTAssertEqual(plan.values["editorFontSize"] as? Int,17)
        try plan.read(Data(#"[{"command":"workbench.action.quickOpen","key":"cmd+j"},{"command":"actions.find","key":"cmd+k cmd+f"},{"command":"actions.find","key":"cmd+i","when":"editorTextFocus"}]"#.utf8),name:"keys")
        XCTAssertEqual(plan.keys,["quickOpen":"cmd+j"])
        try plan.read(Data(##"{"colors":{"editor.background":"#123456","editor.foreground":"#EFEFEF"},"tokenColors":[{"scope":"keyword","settings":{"foreground":"#ABCDEF"}}]}"##.utf8),name:"Custom")
        XCTAssertEqual(plan.colors?[0],0x123456)
        XCTAssertEqual(plan.colors?[5],0xABCDEF)
        XCTAssertTrue(plan.dark)
        XCTAssertNil(CodeImport.shortcut("i"))
    }
    func testTrustNamespacesAndLegacyTabs() throws {
        let state = WorkspaceTrust.enforced
        WorkspaceTrust.enforced = true
        defer { WorkspaceTrust.enforced = state }
        let suite = UUID().uuidString,defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let local = WorkspaceSession.local(path:"/app"),ssh = WorkspaceSession.ssh(host:"local",path:"/app")
        XCTAssertFalse(WorkspaceTrust.allowed(local,defaults:defaults))
        defaults.set(true,forKey:WorkspaceTrust.key(local))
        XCTAssertTrue(WorkspaceTrust.allowed(local,defaults:defaults))
        XCTAssertFalse(WorkspaceTrust.allowed(ssh,defaults:defaults))
        WorkspaceTabs(workspace:local,paths:["a","b"],active:"b",pinned:["a"]).save(defaults:defaults)
        XCTAssertEqual(WorkspaceTabs.load(for:local,defaults:defaults)?.pinned,["a"])
    }
    func testHistoryBoundsAndIsolation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = LocalHistory(directory:dir.appendingPathComponent("backup"))
        let url = dir.appendingPathComponent("demo").resolvingSymlinksInPath()
        for n in 0...31 { try store.record(Data(String(n).utf8),path:url.path,reason:"Save") }
        XCTAssertEqual(store.entries(url.path).count,30)
        XCTAssertTrue(store.entries(url.path,host:"example").isEmpty)
        let before = Data([0,128,255])
        try before.write(to:url)
        try store.beforeDiscard(root:dir,relative:"demo")
        let first = try XCTUnwrap(store.entries(url.path).first)
        XCTAssertEqual(try Data(contentsOf:first),before)
        try store.beforeDiscard(root:dir,relative:"demo")
        XCTAssertEqual(store.entries(url.path).first,first)
        XCTAssertThrowsError(try store.beforeDiscard(root:dir,relative:"../escape"))
    }
    func testTabsAndUnifiedPicker() throws {
        _ = NSApplication.shared
        let owner = WorkspaceController()
        defer { owner.window?.orderOut(nil); owner.recoveryTimer?.invalidate(); owner.languageServices.stop() }
        owner.wrapping = true
        for i in 0..<16 { owner.documents.append(OpenDocument(DocumentBuffer(text:"func hello\(i)() {}"))) }
        let last = try XCTUnwrap(owner.documents.last)
        owner.activate(last)
        owner.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(owner.tabLines,1)
        let menu = NSMenuItem()
        menu.representedObject = last.buffer.id
        owner.pinTab(menu)
        XCTAssertTrue(owner.documents.first === last)
        XCTAssertEqual(owner.orderedRows.count,16)
        owner.omni("@hello") { XCTAssertEqual($0.first?.title,"hello15") }
        owner.omni("^") { XCTAssertEqual($0.count,16) }
        owner.omni("?") { XCTAssertEqual($0.count,8) }
        owner.omni(">") { XCTAssertGreaterThan($0.count,6) }
        owner.wrapping = false; owner.renderTabs()
        XCTAssertEqual(owner.tabs.arrangedSubviews.count,16)
        XCTAssertEqual(owner.tabLines,1)
    }
    func testSearchPrefersUnsavedText() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("demo.txt")
        try "old".write(to:url,atomically:true,encoding:.utf8)
        let result = try ToolSidebar.lookup("fresh",project:dir,exact:false,remote:nil,overrides:[url:"fresh"]).get()
        XCTAssertEqual(result.0.count,1)
        XCTAssertEqual(result.0.first?.line,1)
    }
}
