import Foundation
import class LinvellCore.GitCommandJournal

struct GitCommandResult: Sendable {
    let stdout: String
    let stderr: String
    let exitCode: Int32

    var succeeded: Bool { exitCode == 0 }
}

struct GitRawCommandResult: Sendable {
    let stdoutData: Data
    let stderr: String
    let exitCode: Int32

    var succeeded: Bool { exitCode == 0 }
}

enum GitError: LocalizedError, Sendable {
    case gitNotFound
    case commandFailed(args: [String], exitCode: Int32, stderr: String)
    // 同时保留提交失败和暂存区清理失败的信息。
    case commitCleanupFailed(commit: String, cleanup: String)
    case directoryNotFound(String)
    case invalidRepository(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .gitNotFound:
            return L10n.t("未找到系统 git 命令，请先安装 Xcode Command Line Tools。", "System git command not found. Please install Xcode Command Line Tools.")
        case let .commandFailed(args, code, stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
            return L10n.t("git \(args.prefix(3).joined(separator: " ")) 执行失败（退出码 \(code)）", "git \(args.prefix(3).joined(separator: " ")) failed (exit code \(code))")
        case let .commitCleanupFailed(commit, cleanup):
            return L10n.t(
                "提交失败：\(commit)\n清理待添加条目失败：\(cleanup)",
                "Commit failed: \(commit)\nCould not clear intent-to-add entries: \(cleanup)"
            )
        case let .directoryNotFound(path):
            return L10n.t("目录不存在：\(path)", "Directory does not exist: \(path)")
        case let .invalidRepository(path):
            return L10n.t("不是有效的 Git 仓库：\(path)", "Not a valid Git repository: \(path)")
        case .cancelled:
            return L10n.t("操作已取消", "Operation cancelled")
        }
    }
}

actor GitRunner {
    static let shared = GitRunner()

    private let gitExecutablePath: String?
    private let baseEnvironment: [String: String]

    init() {
        let candidates = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        self.gitExecutablePath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) }

        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(existing):\(defaultPath)"
        } else {
            env["PATH"] = defaultPath
        }
        self.baseEnvironment = env
    }

    var gitPath: String? { gitExecutablePath }

    func versionString() async -> String {
        guard let executable = gitExecutablePath else { return L10n.t("未安装", "Not Installed") }
        do {
            let result = try await run(args: ["--version"], in: NSHomeDirectory(), executableOverride: executable)
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return L10n.t("未知", "Unknown")
        }
    }

    @discardableResult
    func run(
        args: [String],
        in directory: String,
        stdinData: Data? = nil,
        allowFailure: Bool = false,
        executableOverride: String? = nil,
        extraEnvironment: [String: String] = [:]
    ) async throws -> GitCommandResult {
        if SSHGitRoute.matches(directory) {
            let result = try await SSHGitRoute.execute(directory,args,stdinData,allowFailure,extraEnvironment)
            return GitCommandResult(stdout:String(decoding:result.stdoutData,as:UTF8.self),stderr:result.stderr,exitCode:result.exitCode)
        }
        guard let executable = executableOverride ?? gitExecutablePath else {
            throw GitError.gitNotFound
        }
        guard FileManager.default.fileExists(atPath: directory) else {
            throw GitError.directoryNotFound(directory)
        }

        let started = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        if extraEnvironment.isEmpty {
            process.environment = baseEnvironment
        } else {
            var merged = baseEnvironment
            for (k, v) in extraEnvironment {
                merged[k] = v
            }
            process.environment = merged
        }

        let credentialDirectory = try executableOverride == nil ? GitCredentials.configure(process, args: args) : nil
        defer {
            if let credentialDirectory { try? FileManager.default.removeItem(at: credentialDirectory) }
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdinPipe = stdinData != nil ? Pipe() : nil
        if let stdinPipe {
            process.standardInput = stdinPipe
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let outBox = DataBox()
                let errBox = DataBox()
                let group = DispatchGroup()
                // A short-lived process can terminate before run() returns.
                // Register both readers before the termination handler can notify.
                group.enter()
                group.enter()

                process.terminationHandler = { terminatedProcess in
                    // Wait until both pipes have been drained to EOF before reading buffers.
                    group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        let stdoutStr = String(data: outBox.data, encoding: .utf8)
                            ?? String(decoding: outBox.data, as: UTF8.self)
                        let stderrStr = String(data: errBox.data, encoding: .utf8)
                            ?? String(decoding: errBox.data, as: UTF8.self)
                        let result = GitCommandResult(
                            stdout: stdoutStr,
                            stderr: credentialDirectory == nil ? stderrStr : GitCredentials.message(stderrStr),
                            exitCode: terminatedProcess.terminationStatus
                        )
                        if executableOverride == nil {
                            GitCommandJournal.shared.recordCommand(args,directory:directory,started:started,
                                exitCode:result.exitCode,bytes:outBox.data.count + errBox.data.count)
                        }
                        if !allowFailure && !result.succeeded {
                            continuation.resume(throwing: GitError.commandFailed(
                                args: args,
                                exitCode: result.exitCode,
                                stderr: result.stderr
                            ))
                        } else {
                            continuation.resume(returning: result)
                        }
                    }
                }

                do {
                    try process.run()
                } catch {
                    group.leave()
                    group.leave()
                    continuation.resume(throwing: error)
                    return
                }

                // Drain stdout and stderr concurrently to avoid 64KB pipe buffer deadlocks.
                DispatchQueue.global(qos: .userInitiated).async {
                    outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                if let stdinPipe, let stdinData {
                    DispatchQueue.global(qos: .userInitiated).async {
                        stdinPipe.fileHandleForWriting.write(stdinData)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    @discardableResult
    func runRawData(
        args: [String],
        in directory: String,
        allowFailure: Bool = false,
        executableOverride: String? = nil,
        extraEnvironment: [String: String] = [:]
    ) async throws -> GitRawCommandResult {
        if SSHGitRoute.matches(directory) {
            return try await SSHGitRoute.execute(directory,args,nil,allowFailure,extraEnvironment)
        }
        guard let executable = executableOverride ?? gitExecutablePath else {
            throw GitError.gitNotFound
        }
        guard FileManager.default.fileExists(atPath: directory) else {
            throw GitError.directoryNotFound(directory)
        }

        let started = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        if extraEnvironment.isEmpty {
            process.environment = baseEnvironment
        } else {
            var merged = baseEnvironment
            for (k, v) in extraEnvironment {
                merged[k] = v
            }
            process.environment = merged
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let outBox = DataBox()
                let errBox = DataBox()
                let group = DispatchGroup()
                // A short-lived process can terminate before run() returns.
                // Register both readers before the termination handler can notify.
                group.enter()
                group.enter()

                process.terminationHandler = { terminatedProcess in
                    group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        let stderrStr = String(data: errBox.data, encoding: .utf8)
                            ?? String(decoding: errBox.data, as: UTF8.self)
                        let result = GitRawCommandResult(
                            stdoutData: outBox.data,
                            stderr: stderrStr,
                            exitCode: terminatedProcess.terminationStatus
                        )
                        if executableOverride == nil {
                            GitCommandJournal.shared.recordCommand(args,directory:directory,started:started,
                                exitCode:result.exitCode,bytes:outBox.data.count + errBox.data.count)
                        }
                        if !allowFailure && !result.succeeded {
                            continuation.resume(throwing: GitError.commandFailed(
                                args: args,
                                exitCode: result.exitCode,
                                stderr: stderrStr
                            ))
                        } else {
                            continuation.resume(returning: result)
                        }
                    }
                }

                do {
                    try process.run()
                } catch {
                    group.leave()
                    group.leave()
                    continuation.resume(throwing: error)
                    return
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}
