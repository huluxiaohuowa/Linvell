import Foundation

struct BranchActionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ chinese: String, _ english: String) {
        message = L10n.t(chinese, english)
    }

    static func detail(_ error: Error) -> String {
        let text = error.localizedDescription
        if error is BranchActionError { return text }
        if text.contains("would be overwritten") {
            return L10n.t("切换会覆盖本地修改。请先提交、贮藏或移走冲突文件，也可以关闭「创建后立即切换」。",
                          "Local files would be overwritten. Commit, stash or move them, or turn off checkout after creation.")
        }
        if text.contains("already exists") {
            return L10n.t("本地分支已存在，请选择已有分支或修改名称。", "Branch already exists. Choose it or use another name.")
        }
        if text.contains("already checked out") || text.contains("used by worktree") {
            return L10n.t("分支正在其他工作树中使用，请前往对应工作树。", "Branch in use. Open its worktree instead.")
        }
        return L10n.t("操作失败：", "Operation failed: ") + text
    }
}

extension GitService {
    static func validateBranchName(at path: String, name: String, branches: [GitBranch]) async throws {
        // --branch expands @{-N}. Only accept the literal name the user entered.
        guard !name.isEmpty, !name.hasPrefix("-"), !name.contains("\0"),
              !name.contains("@{"), name != "HEAD" else {
            throw BranchActionError("分支名称不合法。", "Invalid branch name.")
        }
        let result = try await GitRunner.shared.run(
            args: ["check-ref-format", "--branch", name], in: path, allowFailure: true
        )
        guard result.succeeded else {
            throw BranchActionError("分支名不合法，请检查空格、特殊字符或斜杠。", "Invalid branch name. Check spaces, special characters and slashes.")
        }
        for branch in branches where !branch.isRemote {
            let local = branch.localName
            if name == local {
                throw BranchActionError("本地分支 \(name) 已存在，请选择已有分支或修改名称。", "Local branch \(name) already exists. Choose it or rename the new branch.")
            }
            if name.hasPrefix(local + "/") || local.hasPrefix(name + "/") {
                throw BranchActionError("与本地分支 \(local) 存在路径冲突。", "Name conflicts with the path of local branch \(local).")
            }
        }
    }
}

extension GitService {
    static func setMissingUpstream(at path: String, local: GitBranch, remote: GitBranch) async throws {
        guard !local.isRemote, remote.isRemote else {
            throw BranchActionError("请选择本地和远程分支。", "Select a local and a remote branch.")
        }
        let runner = GitRunner.shared
        for key in ["remote", "merge"] {
            let setting = try await runner.run(
                args: ["config", "--get", "branch.\(local.localName).\(key)"], in: path, allowFailure: true
            )
            guard setting.exitCode == 1 else {
                throw BranchActionError("已有跟踪配置，未更改上游。", "Existing upstream settings were left unchanged.")
            }
        }
        try await runner.run(args: ["branch", "--set-upstream-to=\(remote.fullRef)", "--", local.localName], in: path)
    }
}

extension GitService {
    static func branchStartCommit(at path: String, input: String) async throws -> GitCommit {
        let invalid = BranchActionError("请输入有效且唯一的提交哈希。", "Enter a valid, unambiguous commit hash.")
        guard (4...64).contains(input.count), input.allSatisfy(\.isHexDigit) else { throw invalid }
        let result = try await GitRunner.shared.run(
            args: ["rev-parse", "--verify", "--quiet", "--end-of-options", "\(input)^{commit}"],
            in: path, allowFailure: true
        )
        let hash = result.stdout.trimmingCharacters(in: .newlines)
        guard result.succeeded, hash.hasPrefix(input.lowercased()),
              let commit = try await commitInfo(at: path, hash: hash) else { throw invalid }
        return commit
    }
}

extension GitService {
    /// FETCH_HEAD belongs to this worktree and may also be written by another Git client.
    static func lastFetchDate(at path: String) -> Date? {
        guard let directory = resolveGitDirectory(at: path) else { return nil }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FETCH_HEAD")
        guard let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              (info.fileSize ?? 0) > 0 else { return nil }
        return info.contentModificationDate
    }

    /// No pruning: preserve manually fetched refs such as origin/pr/14.
    /// Explicitly request the selected head so a deleted remote branch cannot
    /// silently fall back to its stale cached counterpart.
    static func fetchBranchSource(at path: String, remote: String, selected: GitBranch? = nil) async throws {
        let git = GitRunner.shared
        let names = try await git.run(args: ["remote"], in: path)
        guard !remote.isEmpty, names.stdout.split(separator: "\n").contains(Substring(remote)),
              selected == nil || selected?.remoteName == remote else {
            throw BranchActionError("远程仓库已变化，请重新选择。", "Remote changed. Select it again.")
        }
        var args = ["fetch", "--no-prune", "--no-tags", "--", remote]
        if let selected { args.append("refs/heads/\(selected.remoteBranchName)") }
        try await git.run(args: args, in: path)
        if let selected {
            let refs = try await git.run(args: ["rev-parse", "FETCH_HEAD", selected.fullRef], in: path)
            let hashes = refs.stdout.split(separator: "\n")
            guard hashes.count == 2, hashes[0] == hashes[1] else {
                throw BranchActionError("抓取结果与跟踪引用不符，未创建分支，请刷新后重试。",
                                        "Fetched tip differs from the tracking ref. Refresh and retry.")
            }
        }
    }
}
