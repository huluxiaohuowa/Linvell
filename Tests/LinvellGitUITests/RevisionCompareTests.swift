import Foundation
import Testing
@testable import LinvellGitUI

struct RevisionCompareParserTests {
    @Test func computesCompareSpecArgsForAllEndpointCombinations() {
        let base = CompareEndpoint(kind: .localBranch, ref: "main", displayName: "main", subtitle: nil)
        let target = CompareEndpoint(kind: .localBranch, ref: "feat/demo", displayName: "feat/demo", subtitle: nil)
        let wt = CompareEndpoint.workingTree()

        #expect(GitService.compareSpecArgs(base: base, target: target, mode: .twoDot) == ["main", "feat/demo"])
        #expect(GitService.compareSpecArgs(base: base, target: target, mode: .threeDot) == ["main...feat/demo"])
        #expect(GitService.compareSpecArgs(base: base, target: wt, mode: .twoDot) == ["main"])
        #expect(GitService.compareSpecArgs(base: wt, target: target, mode: .twoDot) == ["-R", "feat/demo"])
        #expect(GitService.compareSpecArgs(base: wt, target: wt, mode: .twoDot).isEmpty)
    }

    @Test func parsesCompareFilesIncludingRenamesUnicodeSpacesAndBinaries() {
        let nameStatusRaw = [
            "M", "Sources/App.swift",
            "A", "Sources/新 文件.swift",
            "D", "Old.txt",
            "R100", "Sources/Old Name.swift", "Sources/New Name.swift",
            "A", "assets/logo.png"
        ].joined(separator: "\0") + "\0"

        let numstatRaw = [
            "12\t3\tSources/App.swift",
            "20\t0\tSources/新 文件.swift",
            "0\t5\tOld.txt",
            "4\t2\t\0Sources/Old Name.swift\0Sources/New Name.swift",
            "-\t-\tassets/logo.png"
        ].joined(separator: "\0") + "\0"

        let files = GitService.parseCompareFiles(numstatRaw: numstatRaw, nameStatusRaw: nameStatusRaw)
        #expect(files.count == 5)

        #expect(files[0].status == "M" && files[0].additions == 12 && files[0].deletions == 3 && !files[0].isBinary)
        #expect(files[1].status == "A" && files[1].path == "Sources/新 文件.swift" && files[1].additions == 20)
        #expect(files[2].status == "D" && files[2].deletions == 5)
        #expect(files[3].status == "R" && files[3].oldPath == "Sources/Old Name.swift" && files[3].path == "Sources/New Name.swift" && files[3].additions == 4 && files[3].deletions == 2)
        #expect(files[4].status == "A" && files[4].isBinary == true && files[4].additions == 0 && files[4].deletions == 0)
    }

    @Test func buildsSortedCollapsibleAndFilteredCompareTreeRows() {
        let files = [
            CompareFileStat(path: "README.md", oldPath: nil, status: "M", additions: 2, deletions: 1, isBinary: false),
            CompareFileStat(path: "Sources/UI/CompareView.swift", oldPath: nil, status: "A", additions: 100, deletions: 0, isBinary: false),
            CompareFileStat(path: "Sources/Old.swift", oldPath: "Sources/Legacy.swift", status: "R", additions: 3, deletions: 2, isBinary: false)
        ]

        let expanded = FlatCompareTreeRow.buildAndFlatten(files: files)
        #expect(expanded.first?.isDirectory == true)
        #expect(expanded.first?.name == "Sources")
        #expect(expanded.first?.fileCount == 2)
        #expect(expanded.last?.name == "README.md")

        let collapsed = FlatCompareTreeRow.buildAndFlatten(files: files, collapsedDirectories: ["Sources"])
        #expect(!collapsed.contains(where: { $0.fullPath == "Sources/UI/CompareView.swift" }))
        #expect(collapsed.contains(where: { $0.fullPath == "Sources" && $0.isCollapsed }))

        // Filtering matches oldPath for renamed files and auto-expands parent directories
        let filtered = FlatCompareTreeRow.buildAndFlatten(
            files: files,
            filterText: "legacy",
            collapsedDirectories: ["Sources"]
        )
        #expect(filtered.contains(where: { $0.fullPath == "Sources" && !$0.isCollapsed }))
        #expect(filtered.contains(where: { $0.fullPath == "Sources/Old.swift" }))
        #expect(!filtered.contains(where: { $0.fullPath == "README.md" }))
    }
}

struct RevisionCompareIntegrationTests {
    @Test func endToEndTwoDotThreeDotCommitsRenameWorkingTreeAndStashCompare() async throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXCompareE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let path = tempRoot.path
        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "Comparator")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "compare@example.com")

        // Base commit on main
        let srcDir = tempRoot.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let mainOnlyURL = tempRoot.appendingPathComponent("main-only.txt")
        let renameOldURL = srcDir.appendingPathComponent("Old.swift")
        let binURL = tempRoot.appendingPathComponent("bin.dat")

        try "base\n".write(to: mainOnlyURL, atomically: true, encoding: .utf8)
        try "let a = 1\nlet b = 2\nlet c = 3\nlet d = 4\nlet e = 5\nlet f = 6\n".write(to: renameOldURL, atomically: true, encoding: .utf8)
        try Data([0x00, 0x01, 0x02, 0x03]).write(to: binURL)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: initial base")
        let baseHash = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Branch feature/demo: rename Old -> New, modify New, add feat-only.txt (2 commits ahead)
        try await GitRunner.shared.run(args: ["checkout", "-b", "feature/demo"], in: path)
        let renameNewURL = srcDir.appendingPathComponent("New.swift")
        try await GitRunner.shared.run(args: ["mv", "Sources/Old.swift", "Sources/New.swift"], in: path)
        try "let a = 1\nlet b = 22\nlet c = 3\nlet d = 4\nlet e = 5\nlet f = 6\n".write(to: renameNewURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "refactor: rename Old to New")

        let featOnlyURL = tempRoot.appendingPathComponent("feat-only.txt")
        try "feature line\n".write(to: featOnlyURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: add feature file")
        let featHash = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Back to main: add an independent change (main is 1 commit ahead of merge-base)
        try await GitRunner.shared.run(args: ["checkout", "main"], in: path)
        try "base\nmain line\n".write(to: mainOnlyURL, atomically: true, encoding: .utf8)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "chore: update main-only file")

        let mainEP = CompareEndpoint(kind: .localBranch, ref: "main", displayName: "main", subtitle: nil)
        let featEP = CompareEndpoint(kind: .localBranch, ref: "feature/demo", displayName: "feature/demo", subtitle: nil)

        // 1. Two-dot compare includes main-only.txt + feature changes
        let twoDotSummary = try await GitService.compareSummary(at: path, base: mainEP, target: featEP, mode: .twoDot)
        #expect(twoDotSummary.files.contains(where: { $0.path == "main-only.txt" }))
        #expect(twoDotSummary.files.contains(where: { $0.path == "feat-only.txt" }))
        let twoDotRenamed = twoDotSummary.files.contains {
            $0.status == "R" && $0.oldPath == "Sources/Old.swift" && $0.path == "Sources/New.swift"
        }
        #expect(twoDotRenamed)
        #expect(twoDotSummary.commitsAhead.count == 2)
        #expect(twoDotSummary.commitsBehindCount == 1)

        // 2. Three-dot compare (merge-base -> feature/demo) excludes main-only.txt
        let threeDotSummary = try await GitService.compareSummary(at: path, base: mainEP, target: featEP, mode: .threeDot)
        #expect(!threeDotSummary.files.contains(where: { $0.path == "main-only.txt" }))
        #expect(threeDotSummary.files.contains(where: { $0.path == "feat-only.txt" }))
        let threeDotRenamed = threeDotSummary.files.contains {
            $0.status == "R" && $0.oldPath == "Sources/Old.swift" && $0.path == "Sources/New.swift"
        }
        #expect(threeDotRenamed)

        // 3. Commit-to-commit file diff across rename
        let cBase = CompareEndpoint(kind: .commit, ref: baseHash, displayName: String(baseHash.prefix(7)), subtitle: nil)
        let cFeat = CompareEndpoint(kind: .commit, ref: featHash, displayName: String(featHash.prefix(7)), subtitle: nil)
        let renamedDiff = try await GitService.compareFileDiff(
            at: path,
            base: cBase,
            target: cFeat,
            mode: .twoDot,
            filePath: "Sources/New.swift",
            oldPath: "Sources/Old.swift"
        )
        #expect(renamedDiff.count == 1)
        #expect(renamedDiff[0].additionsCount == 1)
        #expect(renamedDiff[0].deletionsCount == 1)

        // 4. Compare revision against working tree
        try "base\nmain line\nworking tree edit\n".write(to: mainOnlyURL, atomically: true, encoding: .utf8)
        let wtSummary = try await GitService.compareSummary(at: path, base: mainEP, target: .workingTree(), mode: .twoDot)
        #expect(wtSummary.files.count == 1)
        #expect(wtSummary.files[0].path == "main-only.txt")
        #expect(wtSummary.commitsAhead.isEmpty)
        #expect(wtSummary.commitsBehindCount == 0)

        // 5. Save stash and compare stash vs working tree
        try await GitService.saveStash(at: path, message: "wip compare", includeUntracked: false)
        let stashes = try await GitService.stashes(at: path)
        let stash = try #require(stashes.first)
        let stashVsWT = try await GitService.compareSummary(at: path, base: .stash(stash), target: .workingTree(), mode: .twoDot)
        #expect(stashVsWT.files.count == 1)
        #expect(stashVsWT.files[0].path == "main-only.txt")
    }
}
