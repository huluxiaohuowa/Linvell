import AppKit
import Foundation

enum ImageRevisionRef: Equatable, Hashable, Sendable {
    case workingTree
    case index
    case revision(String)
    case mergeBase(String, String)
}

struct ImageDiffSource: Equatable, Hashable, Sendable {
    let repoPath: String
    let oldPath: String?
    let newPath: String
    let oldRef: ImageRevisionRef?
    let newRef: ImageRevisionRef?

    init(
        repoPath: String,
        oldPath: String? = nil,
        newPath: String,
        oldRef: ImageRevisionRef?,
        newRef: ImageRevisionRef?
    ) {
        self.repoPath = repoPath
        self.oldPath = oldPath
        self.newPath = newPath
        self.oldRef = oldRef
        self.newRef = newRef
    }

    var effectiveOldPath: String {
        oldPath ?? newPath
    }

    /// Convenience factory for a working tree / staged file change in `ChangesView` or `HistoryView`.
    static func forWorkingChange(
        repoPath: String,
        file: GitFileChange,
        staged: Bool
    ) -> ImageDiffSource? {
        guard ImageDiffService.isSupportedImagePath(file.path)
            || (file.oldPath.map(ImageDiffService.isSupportedImagePath) ?? false) else {
            return nil
        }

        if staged {
            let oldRef: ImageRevisionRef? = file.indexKind == .added ? nil : .revision("HEAD")
            let newRef: ImageRevisionRef? = file.indexKind == .deleted ? nil : .index
            return ImageDiffSource(
                repoPath: repoPath,
                oldPath: file.oldPath,
                newPath: file.path,
                oldRef: oldRef,
                newRef: newRef
            )
        }

        if file.isUntracked {
            return ImageDiffSource(
                repoPath: repoPath,
                oldPath: nil,
                newPath: file.path,
                oldRef: nil,
                newRef: .workingTree
            )
        }

        let oldRef: ImageRevisionRef? = file.isStaged ? .index : .revision("HEAD")
        let newRef: ImageRevisionRef? = file.workTreeKind == .deleted ? nil : .workingTree
        return ImageDiffSource(
            repoPath: repoPath,
            oldPath: file.oldPath,
            newPath: file.path,
            oldRef: oldRef,
            newRef: newRef
        )
    }

    /// Convenience factory for a file inside a commit (comparing against first parent).
    static func forCommitFile(
        repoPath: String,
        commitHash: String,
        filePath: String,
        oldPath: String? = nil,
        status: String? = nil
    ) -> ImageDiffSource? {
        let candidatePath = status == "D" ? (oldPath ?? filePath) : filePath
        guard ImageDiffService.isSupportedImagePath(candidatePath)
            || (oldPath.map(ImageDiffService.isSupportedImagePath) ?? false) else {
            return nil
        }

        let upperStatus = status?.uppercased().prefix(1)
        let oldRef: ImageRevisionRef? = upperStatus == "A" ? nil : .revision("\(commitHash)^")
        let newRef: ImageRevisionRef? = upperStatus == "D" ? nil : .revision(commitHash)
        return ImageDiffSource(
            repoPath: repoPath,
            oldPath: oldPath,
            newPath: filePath,
            oldRef: oldRef,
            newRef: newRef
        )
    }
}

enum ImageDiffCompareMode: String, CaseIterable, Identifiable, Sendable {
    case sideBySide = "sideBySide"
    case swipe = "swipe"
    case onionSkin = "onionSkin"

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .sideBySide: return lang.t("并排", "Side-by-Side")
        case .swipe: return lang.t("卷帘", "Swipe")
        case .onionSkin: return lang.t("叠加", "Onion")
        }
    }

    var icon: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .swipe: return "slider.horizontal.below.rectangle"
        case .onionSkin: return "square.on.square"
        }
    }
}

final class LoadedImageSide: @unchecked Sendable {
    let image: NSImage
    let pixelWidth: Int
    let pixelHeight: Int
    let byteSize: Int64

    init(image: NSImage, pixelWidth: Int, pixelHeight: Int, byteSize: Int64) {
        self.image = image
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteSize = byteSize
    }

    var dimensionText: String {
        "\(pixelWidth) × \(pixelHeight)"
    }
}

enum ImageLoadOutcome: Sendable {
    case absent
    case loaded(LoadedImageSide)
    case tooLarge(byteSize: Int64)
    case unsupported(byteSize: Int64)

    var loadedSide: LoadedImageSide? {
        if case let .loaded(side) = self { return side }
        return nil
    }
}

struct ImageDiffPayload: Sendable {
    let old: ImageLoadOutcome
    let new: ImageLoadOutcome

    var hasBothImages: Bool {
        old.loadedSide != nil && new.loadedSide != nil
    }

    var hasAnyImage: Bool {
        old.loadedSide != nil || new.loadedSide != nil
    }

    var isTooLarge: Bool {
        if case .tooLarge = old { return true }
        if case .tooLarge = new { return true }
        return false
    }

    var largestTooLargeBytes: Int64? {
        var maxBytes: Int64?
        if case let .tooLarge(b) = old { maxBytes = max(maxBytes ?? 0, b) }
        if case let .tooLarge(b) = new { maxBytes = max(maxBytes ?? 0, b) }
        return maxBytes
    }
}
