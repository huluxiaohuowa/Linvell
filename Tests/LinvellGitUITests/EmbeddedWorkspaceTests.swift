import AppKit
import Metal
import XCTest
import class LinvellCore.GitCommandJournal
@testable import LinvellGitUI

final class EmbeddedWorkspaceTests: XCTestCase {
    @MainActor func testWorkspaceRoutingAndLayout() async throws {
        // The hosted Intel VM can advertise a device but abort in MTLLoader on first draw.
        let env = ProcessInfo.processInfo.environment
        let hostedIntel = env["GITHUB_ACTIONS"] == "true" && env["RUNNER_ARCH"] == "X64"
        try XCTSkipIf(hostedIntel || MTLCreateSystemDefaultDevice() == nil, "Rendering the SwiftUI workspace requires a Metal device")
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("Linvell")
        let other = base.appendingPathComponent("Git Tools")
        defer { try? FileManager.default.removeItem(at:base) }
        for repo in [root,other] {
            try FileManager.default.createDirectory(at:repo,withIntermediateDirectories:true)
            func git(_ args: String...) async throws {
                try await GitRunner.shared.run(args:args,in:repo.path)
            }
            try await git("init","-b","main")
            try await git("config","user.name","Linvell")
            try await git("config","user.email","demo@example.invalid")
            try await git("config","commit.gpgsign","false")
            let file = repo.appendingPathComponent("Editor.swift")
            for (index,message) in ["Create the editor workspace","Add syntax colors","Show changes in the gutter","Keep selection when refreshing"].enumerated() {
                try "let revision = \(index)\n".write(to:file,atomically:true,encoding:.utf8)
                try await git("add","Editor.swift")
                try await git("commit","-m",message)
            }
            try await git("branch","feature/preview","HEAD~2")
            try "let revision = 5\n".write(to:file,atomically:true,encoding:.utf8)
        }
        let store = AppStore(persistence:RepoStorePersistence(baseDirectory:base.appendingPathComponent("state")))
        store.setLanguage(.zhHans)
        let host = LinvellGitHost(path:root.path,store:store)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1380,height:860),styleMask:.titled,backing:.buffered,defer:false)
        let container = NSView(frame:NSRect(x:0,y:0,width:1380,height:860))
        window.contentView = container
        host.sidebarView.frame = NSRect(x:0,y:0,width:260,height:860)
        host.frame = NSRect(x:260,y:0,width:1120,height:860)
        container.addSubview(host.sidebarView)
        container.addSubview(host)
        window.orderBack(nil)
        defer { host.shutdown(); window.orderOut(nil); window.contentView = nil }
        let first = try XCTUnwrap(store.repositories.first)
        let model = store.workspaceModel(for:first)
        for _ in 0..<100 where model.commits.count != 4 || model.unstagedFiles.isEmpty {
            try await Task.sleep(for:.milliseconds(50))
        }
        XCTAssertEqual(model.commits.count,4)
        XCTAssertEqual(model.changesViewMode,.staging)
        XCTAssertEqual(model.unstagedFiles.count,1)
        XCTAssertEqual(host.selectedPath,first.path)
        func capture(_ name:String) async throws {
            try await Task.sleep(for:.milliseconds(450))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.subviews.first?.frame,host.bounds)
            guard let path = ProcessInfo.processInfo.environment["LINVELL_SNAPSHOT_DIR"] else { return }
            let bitmap = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in:container.bounds))
            container.cacheDisplay(in:container.bounds,to:bitmap)
            try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:path).appendingPathComponent("embedded-"+name+".png"))
        }
        LinvellGitHost.applyTheme(dark:false,canvas:.white,panel:.init(white:0.95,alpha:1),foreground:.black,secondary:.darkGray,accent:.systemTeal,selection:.systemTeal.withAlphaComponent(0.2))
        try await capture("history")
        host.showChanges()
        model.selectFile(try XCTUnwrap(model.unstagedFiles.first),staged:false)
        LinvellGitHost.applyTheme(dark:true,canvas:.init(white:0.08,alpha:1),panel:.init(white:0.14,alpha:1),foreground:.white,secondary:.lightGray,accent:.systemMint,selection:.systemMint.withAlphaComponent(0.2))
        try await capture("changes")
        XCTAssertTrue(host.performCommand("stageGitFile"))
        for _ in 0..<60 where !model.hasStagedChanges { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertTrue(model.hasStagedChanges)
        let journal = GitCommandJournal.shared.entries(for:"local\0"+first.path)
        XCTAssertTrue(journal.contains { $0.command == "add" && $0.succeeded })
        XCTAssertFalse(journal.contains { $0.displayCommand.contains("Editor.swift") })
        model.selectedTab = .branches
        try await capture("branches")
        model.selectedTab = .stats
        try await capture("stats")
        await store.addRepository(path:other.path,selectAfter:true)
        let second = try XCTUnwrap(store.repositories.last)
        XCTAssertEqual(host.selectedPath,second.path)
        let next = store.workspaceModel(for:second)
        await next.refreshStatusAndChanges()
        host.showChanges()
        XCTAssertTrue(host.performCommand("stageGitChanges"))
        for _ in 0..<60 where !next.hasStagedChanges { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertTrue(next.hasStagedChanges)
        XCTAssertTrue(host.performCommand("unstageGitChanges"))
        for _ in 0..<60 where next.hasStagedChanges { try await Task.sleep(for:.milliseconds(50)) }
        XCTAssertFalse(next.hasStagedChanges)
        let staged = try await GitRunner.shared.run(args:["diff","--cached","--name-only"],in:root.path)
        XCTAssertEqual(staged.stdout,"Editor.swift\n")
        store.primarySession.selectedDestination = .dashboard
        try await capture("dashboard")
    }
}
