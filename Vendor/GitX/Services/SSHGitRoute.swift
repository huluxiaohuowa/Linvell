import Foundation
import LinvellCore

/// GitX keys models by absolute path. Isolate each SSH catalog, even if a
/// local checkout or another connection has the very same working directory.
final class SSHGitRoute: @unchecked Sendable {
    private static let prefix = "/.linvell-ssh/"
    private static let lock = NSLock()
    private static let routes = NSMapTable<NSString,SSHGitRoute>.strongToWeakObjects()
    private let key = UUID().uuidString
    private let slots = DispatchSemaphore(value:4)
    let repository: GitRepository
    let remote: SSHRemote

    init(_ repository:GitRepository, remote:SSHRemote) {
        self.repository = repository
        self.remote = remote
        Self.lock.withLock { Self.routes.setObject(self,forKey:key as NSString) }
    }
    static func matches(_ path:String) -> Bool { path.hasPrefix(prefix) }
    static func route(_ path:String) -> SSHGitRoute? {
        guard matches(path),let id = path.dropFirst(prefix.count).split(separator:"/").first else { return nil }
        return lock.withLock { routes.object(forKey:String(id) as NSString) }
    }
    func wrap(_ path:String) -> String {
        if Self.route(path) === self { return path }
        return Self.prefix+key+(path.hasPrefix("/") ? path : "/"+path)
    }
    static func path(_ value:String) -> String {
        guard matches(value) else { return value }
        let suffix = value.dropFirst(prefix.count).drop(while:{ $0 != "/" })
        return suffix == "/~" ? "~" : String(suffix)
    }
    static func display(_ value:String) -> String {
        guard let route = route(value) else { return value }
        return route.remote.host+":"+path(value)
    }
    static func execute(_ directory:String,_ args:[String],_ input:Data?,_ allowFailure:Bool,
                        _ environment:[String:String]) async throws -> GitRawCommandResult {
        guard let route = route(directory) else { throw GitError.directoryNotFound(path(directory)) }
        let repo = route.repository.atWorktree(path(directory))
        let arguments = args.first == "worktree" ? args.map { Self.route($0) === route ? path($0) : $0 } : args
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos:.userInitiated).async {
                route.slots.wait()
                defer { route.slots.signal() }
                continuation.resume(with:Result {
                    let (data,stderr,code) = try repo.sshResult(arguments,input:input,sequenceEditor:environment["GIT_SEQUENCE_EDITOR"])
                    if !allowFailure && code != 0 { throw GitError.commandFailed(args:args,exitCode:code,stderr:stderr) }
                    return GitRawCommandResult(stdoutData:data,stderr:stderr,exitCode:code)
                })
            }
        }
    }
}

extension SSHGitRoute {
    static func fileData(_ url:URL,root:String,limit:Int? = nil) throws -> Data {
        if matches(root) {
            guard let route = route(root),Self.route(url.path) === route,!route.repository.usesCustomExecutor,
                  let content = try route.remote.request("review-read",path:path(url.path),digest:"large",
                                                         repositoryRoot:path(root)).content,
                  let data = Data(base64Encoded:content) else { throw CocoaError(.fileReadUnknown) }
            return limit.map { data.prefix($0) } ?? data
        }
        guard let limit else { return try Data(contentsOf:url) }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        return try handle.read(upToCount:limit) ?? Data()
    }

    func exists(_ url:URL) async throws -> Bool {
        try await Task.detached { [self] in
            try remote.request("git-exists",path:Self.path(url.path)).digest == "1"
        }.value
    }

    func save(_ data:Data,at url:URL,root:String,expected:String? = nil) async throws {
        let file = Self.path(url.path), base = Self.path(root)
        try await Task.detached { [self] in
            guard file.hasPrefix(base+"/"),!file.split(separator:"/").contains("..") else { throw CocoaError(.fileWriteInvalidFileName) }
            if try remote.request("git-exists",path:file).digest == "1" {
                let digest = try expected ?? remote.request("review-read",path:file,digest:"large",repositoryRoot:base).digest
                _ = try remote.request("write",path:file,content:data,digest:digest,repositoryRoot:base)
            } else {
                guard expected == nil || expected == "missing" else { throw CocoaError(.fileNoSuchFile) }
                _ = try remote.request("create",path:file,content:data,repositoryRoot:base)
            }
        }.value
    }
}
