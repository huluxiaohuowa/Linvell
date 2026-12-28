import AppKit
import Foundation
import ImageIO

enum ImageDiffService {
    static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "bmp", "ico", "tiff", "tif"
    ]

    static let defaultMaxAutoBytes: Int64 = 20 * 1024 * 1024
    static let defaultMaxThumbnailDimension: Int = 2000

    static func isSupportedImagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        return supportedExtensions.contains(ext)
    }

    static func formatByteSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func loadDiff(
        source: ImageDiffSource,
        maxAutoBytes: Int64 = defaultMaxAutoBytes,
        maxPixelDimension: Int = defaultMaxThumbnailDimension,
        forceLoad: Bool = false
    ) async -> ImageDiffPayload {
        async let oldOutcome = loadSide(
            repoPath: source.repoPath,
            filePath: source.effectiveOldPath,
            ref: source.oldRef,
            maxAutoBytes: maxAutoBytes,
            maxPixelDimension: maxPixelDimension,
            forceLoad: forceLoad
        )
        async let newOutcome = loadSide(
            repoPath: source.repoPath,
            filePath: source.newPath,
            ref: source.newRef,
            maxAutoBytes: maxAutoBytes,
            maxPixelDimension: maxPixelDimension,
            forceLoad: forceLoad
        )
        return ImageDiffPayload(old: await oldOutcome, new: await newOutcome)
    }

    static func loadSide(
        repoPath: String,
        filePath: String,
        ref: ImageRevisionRef?,
        maxAutoBytes: Int64 = defaultMaxAutoBytes,
        maxPixelDimension: Int = defaultMaxThumbnailDimension,
        forceLoad: Bool = false
    ) async -> ImageLoadOutcome {
        guard let ref, !filePath.isEmpty else { return .absent }

        switch ref {
        case .workingTree:
            let fullURL = URL(fileURLWithPath: repoPath).appendingPathComponent(filePath)
            if SSHGitRoute.matches(repoPath) {
                guard let data = await Task.detached(operation:{ try? SSHGitRoute.fileData(fullURL,root:repoPath) }).value else { return .absent }
                if !forceLoad && data.count > maxAutoBytes { return .tooLarge(byteSize:Int64(data.count)) }
                return await decodeOutcome(from:data,maxPixelDimension:maxPixelDimension)
            }
            guard FileManager.default.fileExists(atPath: fullURL.path) else { return .absent }
            let fileSize = ((try? FileManager.default.attributesOfItem(atPath: fullURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
            if !forceLoad && fileSize > maxAutoBytes {
                return .tooLarge(byteSize: fileSize)
            }
            guard let data = try? Data(contentsOf: fullURL, options: [.mappedIfSafe]) else {
                return .absent
            }
            return await decodeOutcome(from: data, maxPixelDimension: maxPixelDimension)

        case .index:
            return await loadGitObject(
                repoPath: repoPath,
                objectSpec: ":\(filePath)",
                maxAutoBytes: maxAutoBytes,
                maxPixelDimension: maxPixelDimension,
                forceLoad: forceLoad
            )

        case let .revision(rev):
            return await loadGitObject(
                repoPath: repoPath,
                objectSpec: "\(rev):\(filePath)",
                maxAutoBytes: maxAutoBytes,
                maxPixelDimension: maxPixelDimension,
                forceLoad: forceLoad
            )

        case let .mergeBase(baseRev, targetRev):
            let mbResult = try? await GitRunner.shared.run(
                args: ["merge-base", baseRev, targetRev],
                in: repoPath,
                allowFailure: true
            )
            let resolved: String
            if let mbResult, mbResult.succeeded {
                let trimmed = mbResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                resolved = trimmed.isEmpty ? baseRev : trimmed
            } else {
                resolved = baseRev
            }
            return await loadGitObject(
                repoPath: repoPath,
                objectSpec: "\(resolved):\(filePath)",
                maxAutoBytes: maxAutoBytes,
                maxPixelDimension: maxPixelDimension,
                forceLoad: forceLoad
            )
        }
    }

    private static func loadGitObject(
        repoPath: String,
        objectSpec: String,
        maxAutoBytes: Int64,
        maxPixelDimension: Int,
        forceLoad: Bool
    ) async -> ImageLoadOutcome {
        guard let sizeResult = try? await GitRunner.shared.run(
            args: ["cat-file", "-s", objectSpec],
            in: repoPath,
            allowFailure: true
        ), sizeResult.succeeded else {
            return .absent
        }

        let sizeStr = sizeResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let byteSize = Int64(sizeStr), byteSize >= 0 else {
            return .absent
        }
        if !forceLoad && byteSize > maxAutoBytes {
            return .tooLarge(byteSize: byteSize)
        }

        guard let rawResult = try? await GitRunner.shared.runRawData(
            args: ["show", objectSpec],
            in: repoPath,
            allowFailure: true
        ), rawResult.succeeded else {
            return .absent
        }
        return await decodeOutcome(from: rawResult.stdoutData, maxPixelDimension: maxPixelDimension)
    }

    private static func decodeOutcome(from data: Data, maxPixelDimension: Int) async -> ImageLoadOutcome {
        let byteSize = Int64(data.count)
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decodeImage(from: data, maxPixelDimension: maxPixelDimension)
        }.value
        if let decoded {
            return .loaded(decoded)
        }
        return .unsupported(byteSize: byteSize)
    }

    /// Decodes image bytes using ImageIO thumbnail downsampling while reading the original full pixel dimensions.
    static func decodeImage(
        from data: Data,
        maxPixelDimension: Int = defaultMaxThumbnailDimension
    ) -> LoadedImageSide? {
        guard !data.isEmpty,
              let imageSource = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }

        var originalWidth = 0
        var originalHeight = 0
        if let props = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            if (5...8).contains(orientation) {
                originalWidth = h
                originalHeight = w
            } else {
                originalWidth = w
                originalHeight = h
            }
        }

        let targetMax = max(64, maxPixelDimension)
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]

        let cgImage: CGImage
        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) {
            cgImage = thumbnail
        } else if let full = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) {
            cgImage = full
        } else {
            return nil
        }

        if originalWidth <= 0 || originalHeight <= 0 {
            originalWidth = cgImage.width
            originalHeight = cgImage.height
        }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        return LoadedImageSide(
            image: nsImage,
            pixelWidth: originalWidth,
            pixelHeight: originalHeight,
            byteSize: Int64(data.count)
        )
    }
}
