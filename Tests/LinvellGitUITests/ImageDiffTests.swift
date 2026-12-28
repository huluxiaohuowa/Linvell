import AppKit
import Foundation
import Testing
@testable import LinvellGitUI

struct ImageDiffTests {
    private func makePNGData(width: Int, height: Int, color: NSColor) throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ImageDiffTests", code: 1)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ImageDiffTests", code: 2)
        }
        return data
    }

    @Test func detectsSupportedImageExtensionsCaseInsensitively() {
        #expect(ImageDiffService.isSupportedImagePath("docs/images/demo.PNG"))
        #expect(ImageDiffService.isSupportedImagePath("assets/icon.webp"))
        #expect(ImageDiffService.isSupportedImagePath("photo.heic"))
        #expect(ImageDiffService.isSupportedImagePath("favicon.ico"))
        #expect(ImageDiffService.isSupportedImagePath("banner.jpg"))
        #expect(!ImageDiffService.isSupportedImagePath("vector.svg"))
        #expect(!ImageDiffService.isSupportedImagePath("archive.zip"))
        #expect(!ImageDiffService.isSupportedImagePath("README.md"))
        #expect(!ImageDiffService.isSupportedImagePath("noext"))
    }

    @Test func downsamplesLargeImageWhilePreservingOriginalDimensions() throws {
        let data = try makePNGData(width: 800, height: 400, color: .systemBlue)
        guard let decoded = ImageDiffService.decodeImage(from: data, maxPixelDimension: 200) else {
            Issue.record("Expected valid PNG decode")
            return
        }
        // Real metadata dimensions preserved
        #expect(decoded.pixelWidth == 800)
        #expect(decoded.pixelHeight == 400)
        // Decoded backing image downsampled to max 200px
        #expect(max(decoded.image.size.width, decoded.image.size.height) <= 200)
        #expect(decoded.byteSize == Int64(data.count))
    }

    @Test func enforcesSizeGuardAndSupportsForceLoadAndGitLifecycle() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GitXImageDiff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path

        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: path)
        try await GitService.writeLocalConfig(at: path, key: "user.name", value: "Designer")
        try await GitService.writeLocalConfig(at: path, key: "user.email", value: "design@example.com")

        // Use a path containing spaces & unicode to ensure quoting works cleanly
        let imgDir = root.appendingPathComponent("docs/截图 资源", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        let imgRelPath = "docs/截图 资源/logo preview.png"
        let imgURL = root.appendingPathComponent(imgRelPath)

        // 1. Untracked added image
        let v1 = try makePNGData(width: 120, height: 80, color: .systemGreen)
        try v1.write(to: imgURL)
        let addedSource = ImageDiffSource(
            repoPath: path,
            newPath: imgRelPath,
            oldRef: nil,
            newRef: .workingTree
        )
        let addedPayload = await ImageDiffService.loadDiff(source: addedSource)
        #expect(addedPayload.old.loadedSide == nil)
        #expect(addedPayload.new.loadedSide?.pixelWidth == 120)
        #expect(addedPayload.new.loadedSide?.pixelHeight == 80)

        // Too-large guard
        let guarded = await ImageDiffService.loadDiff(source: addedSource, maxAutoBytes: 10, forceLoad: false)
        #expect(guarded.isTooLarge)
        #expect(!guarded.hasAnyImage)
        let forced = await ImageDiffService.loadDiff(source: addedSource, maxAutoBytes: 10, forceLoad: true)
        #expect(forced.new.loadedSide != nil)

        // Commit v1
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "feat: add logo v1")

        // 2. Modified image in working tree & staged
        let v2 = try makePNGData(width: 240, height: 160, color: .systemRed)
        try v2.write(to: imgURL)
        try await GitService.stageAll(at: path)

        let stagedChange = GitFileChange(
            path: imgRelPath,
            oldPath: nil,
            indexKind: .modified,
            workTreeKind: nil,
            isStaged: true,
            isUnstaged: false,
            isUntracked: false,
            isConflicted: false
        )
        let stagedSource = ImageDiffSource.forWorkingChange(repoPath: path, file: stagedChange, staged: true)!
        let stagedPayload = await ImageDiffService.loadDiff(source: stagedSource)
        #expect(stagedPayload.hasBothImages)
        #expect(stagedPayload.old.loadedSide?.pixelWidth == 120)
        #expect(stagedPayload.new.loadedSide?.pixelWidth == 240)

        // Commit v2 and verify commit^ vs commit
        try await GitService.commit(at: path, message: "feat: update logo v2")
        let v2Hash = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let commitSource = ImageDiffSource.forCommitFile(
            repoPath: path,
            commitHash: v2Hash,
            filePath: imgRelPath,
            status: "M"
        )!
        let commitPayload = await ImageDiffService.loadDiff(source: commitSource)
        #expect(commitPayload.hasBothImages)
        #expect(commitPayload.old.loadedSide?.pixelWidth == 120)
        #expect(commitPayload.new.loadedSide?.pixelWidth == 240)

        // 3. Deleted image commit
        try FileManager.default.removeItem(at: imgURL)
        try await GitService.stageAll(at: path)
        try await GitService.commit(at: path, message: "chore: delete logo")
        let delHash = try await GitRunner.shared.run(args: ["rev-parse", "HEAD"], in: path)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let delSource = ImageDiffSource.forCommitFile(
            repoPath: path,
            commitHash: delHash,
            filePath: imgRelPath,
            status: "D"
        )!
        let delPayload = await ImageDiffService.loadDiff(source: delSource)
        #expect(delPayload.old.loadedSide?.pixelWidth == 240)
        #expect(delPayload.new.loadedSide == nil)
    }
}
