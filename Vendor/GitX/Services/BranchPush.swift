import Foundation

/// Capture the source commit as well as the destinations shown in the sheet.
struct BranchPush: Identifiable, Equatable, Sendable {
    enum Target { case upstream, sameName }

    let local: String
    let tip: String
    let upstreamRemote: String
    let upstreamBranch: String
    let pushRemote: String
    let tags: Bool
    let forceWithLease: Bool

    var id: String { tip + ":" + local }
    var upstreamLabel: String { "\(upstreamRemote)/\(upstreamBranch)" }
    var sameNameLabel: String { "\(pushRemote)/\(local)" }
}

extension GitService {
    static func pushChoice(at path: String, tags: Bool = false, forceWithLease: Bool = false) async throws -> BranchPush? {
        let git = GitRunner.shared
        let head = try await git.run(args: ["symbolic-ref", "--quiet", "HEAD"], in: path, allowFailure: true)
        guard head.succeeded else {
            throw BranchActionError("当前处于分离 HEAD，请先切换到本地分支。", "Switch to a local branch before pushing.")
        }
        let ref = head.stdout.trimmingCharacters(in: .newlines)
        let format = "%(refname)%1f%(objectname)%1f%(upstream:remotename)%1f%(upstream:remoteref)%1f%(push:remotename)"
        let info = try await git.run(args: ["for-each-ref", "--format=\(format)", ref], in: path)
        let fields = info.stdout.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
        guard fields.count == 5, fields[0] == ref, ref.hasPrefix("refs/heads/") else {
            throw BranchActionError("无法确认当前分支，请先创建提交。", "No branch tip available. Create a commit first.")
        }
        let local = String(ref.dropFirst("refs/heads/".count))
        guard !fields[2].isEmpty, fields[2] != ".", fields[3].hasPrefix("refs/heads/"),
              fields[3] != ref else { return nil }
        return BranchPush(local: local, tip: fields[1], upstreamRemote: fields[2],
                          upstreamBranch: String(fields[3].dropFirst("refs/heads/".count)),
                          pushRemote: fields[4].isEmpty ? fields[2] : fields[4],
                          tags: tags, forceWithLease: forceWithLease)
    }

    static func push(at path: String, choice: BranchPush, target: BranchPush.Target) async throws {
        guard try await pushChoice(at: path, tags: choice.tags, forceWithLease: choice.forceWithLease) == choice else {
            throw BranchActionError("分支、提交或上游已变化，请重新推送。", "Branch, commit or upstream changed. Start the push again.")
        }
        let remote = target == .upstream ? choice.upstreamRemote : choice.pushRemote
        let destination = "refs/heads/" + (target == .upstream ? choice.upstreamBranch : choice.local)
        var args = ["push"]
        if choice.tags { args.append("--tags") }
        if target == .sameName {
            // An empty expectation means create only, even when a remote ref appeared after the dialog opened.
            args.append("--force-with-lease=\(destination):")
        } else if choice.forceWithLease {
            args.append("--force-with-lease=\(destination)")
        }
        args += ["--", remote, "\(choice.tip):\(destination)"]
        try await GitRunner.shared.run(args: args, in: path)
    }
}
