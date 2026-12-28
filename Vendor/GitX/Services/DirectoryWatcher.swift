import CoreServices
import Foundation

struct DirectoryChangeKind: OptionSet, Sendable {
    let rawValue: Int
    static let worktree = DirectoryChangeKind(rawValue: 1 << 0)
    static let gitMetadata = DirectoryChangeKind(rawValue: 1 << 1)
}

final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private var debounceWorkItem: DispatchWorkItem?
    private var pendingKinds: DirectoryChangeKind = []
    private let gitDirPath: String?
    private let gitCommonDirPath: String?
    private let callback: @Sendable (DirectoryChangeKind) -> Void
    private let queue = DispatchQueue(label: "com.gitx.fsevents", qos: .utility)

    init(
        path: String,
        gitDirPath: String? = nil,
        gitCommonDirPath: String? = nil,
        onChange: @escaping @Sendable (DirectoryChangeKind) -> Void
    ) {
        self.gitDirPath = gitDirPath.map { WorktreePathHelper.canonicalPath($0) }
        self.gitCommonDirPath = gitCommonDirPath.map { WorktreePathHelper.canonicalPath($0) }
        self.callback = onChange
        startWatching(path: path)
    }

    deinit {
        stop()
    }

    /// Classifies raw FSEvents paths into worktree file changes vs `.git` metadata/ref changes.
    static func classify(
        paths: [String],
        gitDirPath: String? = nil,
        gitCommonDirPath: String? = nil
    ) -> DirectoryChangeKind {
        let normalizedGitDir = gitDirPath.map { WorktreePathHelper.canonicalPath($0) }
        let normalizedCommonDir = gitCommonDirPath.map { WorktreePathHelper.canonicalPath($0) }

        let metadataFiles: Set<String> = [
            "HEAD",
            "FETCH_HEAD",
            "ORIG_HEAD",
            "MERGE_HEAD",
            "CHERRY_PICK_HEAD",
            "REVERT_HEAD",
            "packed-refs",
            "COMMIT_EDITMSG",
            "config",
            "shallow",
            "locked"
        ]

        let metadataPrefixes: [String] = [
            "refs/",
            "logs/",
            "rebase-merge/",
            "rebase-apply/",
            "worktrees/"
        ]

        func relativePath(for standardized: String, inside base: String?) -> String? {
            guard let base else { return nil }
            if standardized == base {
                return ""
            }
            let prefix = base == "/" ? "/" : base + "/"
            if standardized.hasPrefix(prefix) {
                return String(standardized.dropFirst(prefix.count))
            }
            return nil
        }

        var result: DirectoryChangeKind = []

        for rawPath in paths {
            let standardized = WorktreePathHelper.canonicalPath(rawPath)
            if standardized.hasSuffix("/.DS_Store") || standardized == ".DS_Store" {
                continue
            }

            let relativeGitPath: String? = {
                if let rel = relativePath(for: standardized, inside: normalizedGitDir) {
                    return rel
                }
                if let rel = relativePath(for: standardized, inside: normalizedCommonDir) {
                    return rel
                }
                if let range = standardized.range(of: "/.git/") {
                    return String(standardized[range.upperBound...])
                }
                if standardized.hasSuffix("/.git") {
                    return ""
                }
                return nil
            }()

            guard let gitRel = relativeGitPath else {
                result.insert(.worktree)
                continue
            }

            // Ignore transient lock files, object pack churn, and fsmonitor daemon internals.
            if gitRel.isEmpty { continue }
            if gitRel.hasSuffix(".lock") { continue }
            if gitRel.hasPrefix("objects/") || gitRel == "objects" { continue }
            if gitRel.hasPrefix("fsmonitor--daemon/") || gitRel == "fsmonitor--daemon" { continue }

            if gitRel == "index" {
                result.insert(.worktree)
                continue
            }

            if metadataFiles.contains(gitRel) || metadataPrefixes.contains(where: { gitRel.hasPrefix($0) }) {
                result.insert(.gitMetadata)
            }
        }

        return result
    }

    private func startWatching(path: String) {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        func isPath(_ candidate: String, insideOrEqual parent: String) -> Bool {
            if candidate == parent { return true }
            let prefix = parent == "/" ? "/" : parent + "/"
            return candidate.hasPrefix(prefix)
        }

        let canonicalRoot = WorktreePathHelper.canonicalPath(path)
        var watchedPaths: [String] = [canonicalRoot]

        func appendMinimalWatchPath(_ candidate: String?) {
            guard let candidate, !candidate.isEmpty else { return }
            if watchedPaths.contains(where: { isPath(candidate, insideOrEqual: $0) }) {
                return
            }
            watchedPaths.removeAll { isPath($0, insideOrEqual: candidate) }
            watchedPaths.append(candidate)
        }

        appendMinimalWatchPath(gitDirPath)
        appendMinimalWatchPath(gitCommonDirPath)

        let pathsToWatch = watchedPaths as CFArray
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)

        let eventCallback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, _, _ in
            guard let clientCallBackInfo else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            let slice = Array(paths.prefix(numEvents))
            let kind = DirectoryWatcher.classify(
                paths: slice,
                gitDirPath: watcher.gitDirPath,
                gitCommonDirPath: watcher.gitCommonDirPath
            )
            guard !kind.isEmpty else { return }
            watcher.scheduleDebounce(adding: kind)
        }

        if let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            eventCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) {
            self.stream = created
            FSEventStreamSetDispatchQueue(created, queue)
            FSEventStreamStart(created)
        }
    }

    private func scheduleDebounce(adding kind: DirectoryChangeKind) {
        pendingKinds.formUnion(kind)
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let flushed = self.pendingKinds
            self.pendingKinds = []
            guard !flushed.isEmpty else { return }
            self.callback(flushed)
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        queue.async { [weak self] in
            self?.pendingKinds = []
        }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
}
