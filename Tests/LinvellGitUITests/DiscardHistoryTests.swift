import XCTest
import LinvellCore
@testable import LinvellGitUI

final class DiscardHistoryTests:XCTestCase {
    func testDiscardPreservesIndexAndBacksUpWorkingBytes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let url = dir.appendingPathComponent("name with spaces.txt")
        defer {
            try? FileManager.default.removeItem(at:dir)
            if let item = LocalHistory.shared.entries(url.path).first { try? FileManager.default.removeItem(at:item.deletingLastPathComponent()) }
        }
        let repo = GitRepository(root:dir)
        _ = try repo.run(["init","-q"])
        let staged = Data("staged\n".utf8),working = Data("unsaved on disk\n".utf8)
        try staged.write(to:url)
        _ = try repo.run(["add","--",url.lastPathComponent])
        try working.write(to:url)
        let file = GitFileChange(path:url.lastPathComponent,oldPath:nil,indexKind:.added,workTreeKind:.modified,isStaged:true,isUnstaged:true,isUntracked:false,isConflicted:false)
        try await GitService.discardFile(at:dir.path,file:file)
        XCTAssertEqual(try Data(contentsOf:url),staged)
        let backup = try XCTUnwrap(LocalHistory.shared.entries(url.path).first)
        XCTAssertEqual(try Data(contentsOf:backup),working)
        XCTAssertEqual(try repo.run(["show",":"+url.lastPathComponent]).trimmingCharacters(in:.newlines),"staged")
    }
}
