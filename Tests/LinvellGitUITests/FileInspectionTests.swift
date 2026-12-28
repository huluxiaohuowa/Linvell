import Foundation
import Testing
@testable import LinvellGitUI

struct FileInspectionParserTests {
    @Test func parsesFileHistoryWithRenamesMultilineBodyAndUnicodePaths() {
        let raw = [
            "\u{1e}1111111111111111111111111111111111111111\u{1f}1111111\u{1f}2222222222222222222222222222222222222222\u{1f}Alice\u{1f}alice@example.com\u{1f}1700000200\u{1f}HEAD -> main\u{1f}refactor: rename file\u{1f}line 1\nline 2\u{1f}\0\nR100\0Sources/Old Name.swift\0Sources/中文 新文件.swift\0",
            "\u{1e}2222222222222222222222222222222222222222\u{1f}2222222\u{1f}\u{1f}Bob\u{1f}bob@example.com\u{1f}1700000100\u{1f}\u{1f}feat: initial add\u{1f}\u{1f}\0\nA\0Sources/Old Name.swift\0"
        ].joined()

        let entries = GitService.parseFileHistoryOutput(raw, fallbackPath: "fallback.swift")
        #expect(entries.count == 2)

        #expect(entries[0].commit.shortHash == "1111111")
        #expect(entries[0].commit.authorName == "Alice")
        #expect(entries[0].commit.body == "line 1\nline 2")
        #expect(entries[0].changeStatus == "R")
        #expect(entries[0].previousPath == "Sources/Old Name.swift")
        #expect(entries[0].filePath == "Sources/中文 新文件.swift")

        #expect(entries[1].commit.shortHash == "2222222")
        #expect(entries[1].changeStatus == "A")
        #expect(entries[1].previousPath == nil)
        #expect(entries[1].filePath == "Sources/Old Name.swift")
    }

    @Test func parsesBlamePorcelainWithBlocksEmptyLinesSpacesAndUncommitted() {
        let oldHash = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let newHash = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let zeroHash = String(repeating: "0", count: 40)

        let raw = [
            "\(oldHash) 1 1 2",
            "author Alice",
            "author-mail <alice@example.com>",
            "author-time 1700000000",
            "boundary",
            "summary Initial commit",
            "filename src/My File.swift",
            "\t  let a = 1",
            "\(oldHash) 2 2",
            "author Alice",
            "author-mail <alice@example.com>",
            "author-time 1700000000",
            "summary Initial commit",
            "filename src/My File.swift",
            "\t",
            "\(newHash) 3 3 1",
            "author Bob",
            "author-mail <bob@example.com>",
            "author-time 1700001000",
            "previous \(oldHash) src/Old File.swift",
            "summary Update line 3",
            "filename src/My File.swift",
            "\tlet b = 2",
            "\(zeroHash) 4 4 1",
            "author Not Committed Yet",
            "author-mail <not.committed.yet>",
            "author-time 1700002000",
            "summary Version of src/My File.swift from working tree",
            "filename src/My File.swift",
            "\tlet c = 3"
        ].joined(separator: "\n")

        let lines = GitService.parseBlamePorcelain(raw, fallbackPath: "fallback.swift")
        #expect(lines.count == 4)

        // Line 1: block start, preserves leading spaces, oldest ageRank == 0
        #expect(lines[0].isBlockStart == true)
        #expect(lines[0].shortHash == "aaaaaaa")
        #expect(lines[0].authorEmail == "alice@example.com")
        #expect(lines[0].content == "  let a = 1")
        #expect(lines[0].ageRank == 0.0)

        // Line 2: same commit block, empty content line preserved
        #expect(lines[1].isBlockStart == false)
        #expect(lines[1].content == "")
        #expect(lines[1].finalLineNumber == 2)

        // Line 3: new commit block, previous hash + path with space, newest committed ageRank == 1
        #expect(lines[2].isBlockStart == true)
        #expect(lines[2].shortHash == "bbbbbbb")
        #expect(lines[2].previousCommitHash == oldHash)
        #expect(lines[2].previousFilePath == "src/Old File.swift")
        #expect(lines[2].ageRank == 1.0)

        // Line 4: uncommitted WIP line
        #expect(lines[3].isBlockStart == true)
        #expect(lines[3].isUncommitted == true)
        #expect(lines[3].shortHash == "WIP")
        #expect(lines[3].ageRank == 1.0)
        #expect(lines[3].content == "let c = 3")
    }

    @Test func parsesLsTreeAndBuildsSortedCollapsibleFilteredRows() {
        let raw = [
            "100644 blob 1111111111111111111111111111111111111111     128\tREADME.md",
            "100644 blob 2222222222222222222222222222222222222222       -\tSources/App/Main.swift",
            "100644 blob 3333333333333333333333333333333333333333    2048\tSources/文档 说明.md",
            "100644 blob 4444444444444444444444444444444444444444      64\tTests/AppTests.swift"
        ].joined(separator: "\0") + "\0"

        let entries = GitService.parseLsTreeOutput(raw)
        #expect(entries.count == 4)
        #expect(entries[0].size == 128)
        #expect(entries[1].size == nil)
        #expect(entries[2].fileName == "文档 说明.md")

        // Directories sorted before files
        let expanded = FlatHistoricalTreeRow.buildAndFlatten(entries: entries)
        #expect(expanded.first?.isDirectory == true)
        #expect(expanded.first?.name == "Sources")
        #expect(expanded.first?.fileCount == 2)
        #expect(expanded.last?.name == "README.md")

        // Collapsing Sources hides its children
        let collapsed = FlatHistoricalTreeRow.buildAndFlatten(
            entries: entries,
            collapsedDirectories: ["Sources"]
        )
        #expect(!collapsed.contains(where: { $0.fullPath == "Sources/App/Main.swift" }))
        #expect(collapsed.contains(where: { $0.fullPath == "Sources" && $0.isCollapsed }))

        // Filtering automatically expands matching directories
        let filtered = FlatHistoricalTreeRow.buildAndFlatten(
            entries: entries,
            filterText: "main",
            collapsedDirectories: ["Sources", "Sources/App"]
        )
        #expect(filtered.contains(where: { $0.fullPath == "Sources" && !$0.isCollapsed }))
        #expect(filtered.contains(where: { $0.fullPath == "Sources/App/Main.swift" }))
        #expect(!filtered.contains(where: { $0.fullPath == "README.md" }))
    }
}

struct FileInspectionIntegrationTests {
    @Test func endToEndHistoryBlameTreeDiffAndRestore() async throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXInspectE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let path = tempRoot.path
        try await GitService.initRepository(at: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "Inspector")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "inspector@example.com")

        // Commit 1: nested source files + binary file
        let srcDir = tempRoot.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let oldURL = srcDir.appendingPathComponent("Old.swift")
        let readmeURL = tempRoot.appendingPathComponent("README.md")
        let binURL = tempRoot.appendingPathComponent("blob.bin")

        try "let v = 1\nlet keep = true\n".write(to: oldURL, atomically: true, encoding: .utf8)
        try "# Demo\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: binURL)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: initial files")
        let c1 = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Commit 2: modify line 1
        try "let v = 2\nlet keep = true\n".write(to: oldURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "fix: bump v to 2")
        let c2 = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Commit 3: rename Sources/Old.swift -> Sources/New.swift and append line 3
        let newURL = srcDir.appendingPathComponent("New.swift")
        try await GitRunner.shared.run(args: ["mv", "Sources/Old.swift", "Sources/New.swift"], in: path)
        try "let v = 2\nlet keep = true\nlet added = 3\n".write(to: newURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "refactor: rename Old to New")
        let c3 = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Working tree change: add uncommitted line 4 and stage README change
        try "let v = 2\nlet keep = true\nlet added = 3\nlet wip = 4\n".write(to: newURL, atomically: true, encoding: .utf8)
        try "# Demo Updated\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try await GitService.stageFile(at: path, filePath: "README.md")

        // 1. File history with rename following
        let history = try await GitService.fileHistory(at: path, filePath: "Sources/New.swift", followRenames: true)
        #expect(history.count == 3)
        #expect(history[0].commit.hash == c3)
        #expect(history[0].changeStatus == "R")
        #expect(history[0].previousPath == "Sources/Old.swift")
        #expect(history[0].filePath == "Sources/New.swift")
        #expect(history[1].commit.hash == c2)
        #expect(history[1].filePath == "Sources/Old.swift")
        #expect(history[2].commit.hash == c1)
        #expect(history[2].changeStatus == "A")

        // 2. Blame on working tree recognizes WIP line
        let wtBlame = try await GitService.fileBlame(at: path, filePath: "Sources/New.swift", revision: nil)
        #expect(wtBlame.count == 4)
        #expect(wtBlame[0].commitHash == c2)
        #expect(wtBlame[0].previousCommitHash == c1)
        #expect(wtBlame[1].commitHash == c1)
        #expect(wtBlame[2].commitHash == c3)
        #expect(wtBlame[3].isUncommitted == true)

        // Blame on historical commit c1
        let c1Blame = try await GitService.fileBlame(at: path, filePath: "Sources/Old.swift", revision: c1)
        #expect(c1Blame.count == 2)
        #expect(c1Blame.allSatisfy { $0.commitHash == c1 })

        // 3. Complete historical file trees differ across rename
        let treeC1 = try await GitService.commitTreeEntries(at: path, hash: c1)
        let treeC3 = try await GitService.commitTreeEntries(at: path, hash: c3)
        #expect(treeC1.contains(where: { $0.path == "Sources/Old.swift" }))
        #expect(!treeC1.contains(where: { $0.path == "Sources/New.swift" }))
        #expect(treeC3.contains(where: { $0.path == "Sources/New.swift" }))
        #expect(!treeC3.contains(where: { $0.path == "Sources/Old.swift" }))

        // 4. Historical file content & binary detection
        let oldContent = try await GitService.fileContent(at: path, revision: c1, filePath: "Sources/Old.swift")
        #expect(!oldContent.isBinary)
        #expect(oldContent.lines == ["let v = 1", "let keep = true"])

        let binContent = try await GitService.fileContent(at: path, revision: c1, filePath: "blob.bin")
        #expect(binContent.isBinary)

        // 5. Diff between old revision and working tree (across rename) & between two revisions
        let diffVsWT = try await GitService.fileDiffBetweenRevisions(
            at: path,
            filePath: "Sources/New.swift",
            oldRevision: c1,
            oldFilePath: "Sources/Old.swift",
            newRevision: nil
        )
        #expect(diffVsWT.count == 1)
        #expect(diffVsWT[0].additionsCount >= 2)

        let diffTwoRevs = try await GitService.fileDiffBetweenRevisions(
            at: path,
            filePath: "Sources/New.swift",
            oldRevision: c1,
            oldFilePath: "Sources/Old.swift",
            newRevision: c3
        )
        #expect(diffTwoRevs.count == 1)
        #expect(diffTwoRevs[0].deletionsCount == 1)
        #expect(diffTwoRevs[0].additionsCount == 2)

        // 6. Restore old renamed file into current working path without touching staged README
        try await GitService.restoreFile(
            at: path,
            filePath: "Sources/Old.swift",
            fromRevision: c1,
            targetPath: "Sources/New.swift"
        )
        let restoredText = try String(contentsOf: newURL, encoding: .utf8)
        #expect(restoredText == "let v = 1\nlet keep = true\n")

        // Same-path restore preserves staged README change
        try await GitService.restoreFile(
            at: path,
            filePath: "README.md",
            fromRevision: c1
        )
        let workingAfterRestore = try await GitService.workingChanges(at: path)
        let readmeChange = try #require(workingAfterRestore.changes.first(where: { $0.path == "README.md" }))
        #expect(readmeChange.isStaged == true)
        #expect(readmeChange.isUnstaged == true)
    }
}
