import AppKit
import Foundation

final class RepoIconCache: @unchecked Sendable {
    static let shared = RepoIconCache()

    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 256
    }

    func image(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: path),
              let loaded = NSImage(contentsOfFile: path) else {
            return nil
        }
        cache.setObject(loaded, forKey: key)
        return loaded
    }

    func store(_ image: NSImage, for path: String) {
        cache.setObject(image, forKey: path as NSString)
    }

    func remove(for path: String) {
        cache.removeObject(forKey: path as NSString)
    }
}

enum RepoIconError: LocalizedError {
    case unreadableImage
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return L10n.t("无法读取所选图片文件", "Unable to read the selected image file")
        case .encodingFailed:
            return L10n.t("处理图标图片失败", "Failed to process the icon image")
        }
    }
}

enum RepoIconProcessor {
    static func makeNormalizedPNGData(from sourceURL: URL, maxDimension: Int = 256) throws -> (data: Data, image: NSImage) {
        guard let sourceImage = NSImage(contentsOf: sourceURL) else {
            throw RepoIconError.unreadableImage
        }

        let sourceSize: NSSize
        if let rep = sourceImage.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            sourceSize = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        } else {
            sourceSize = sourceImage.size
        }

        guard sourceSize.width > 0, sourceSize.height > 0 else {
            throw RepoIconError.unreadableImage
        }

        let maxDim = CGFloat(max(1, maxDimension))
        let scale = min(1.0, maxDim / max(sourceSize.width, sourceSize.height))
        let targetWidth = max(1, Int((sourceSize.width * scale).rounded()))
        let targetHeight = max(1, Int((sourceSize.height * scale).rounded()))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetWidth,
            pixelsHigh: targetHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw RepoIconError.encodingFailed
        }

        bitmap.size = NSSize(width: targetWidth, height: targetHeight)

        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw RepoIconError.encodingFailed
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight).fill()
        sourceImage.draw(
            in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw RepoIconError.encodingFailed
        }

        let normalizedImage = NSImage(size: NSSize(width: targetWidth, height: targetHeight))
        normalizedImage.addRepresentation(bitmap)
        return (pngData, normalizedImage)
    }
}
