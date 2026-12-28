import Foundation

enum GitReflogActionKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case commit
    case amend
    case reset
    case checkout
    case rebase
    case merge
    case cherryPick
    case pull
    case branch
    case other

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .commit: return lang.t("提交", "Commit")
        case .amend: return lang.t("修正提交", "Amend")
        case .reset: return lang.t("重置", "Reset")
        case .checkout: return lang.t("切换", "Checkout")
        case .rebase: return lang.t("变基", "Rebase")
        case .merge: return lang.t("合并", "Merge")
        case .cherryPick: return lang.t("拣选", "Cherry-pick")
        case .pull: return lang.t("拉取", "Pull")
        case .branch: return lang.t("分支", "Branch")
        case .other: return lang.t("其他", "Other")
        }
    }

    var icon: String {
        switch self {
        case .commit: return "checkmark.circle"
        case .amend: return "pencil.circle"
        case .reset: return "arrow.uturn.backward.circle"
        case .checkout: return "arrow.triangle.branch"
        case .rebase: return "arrow.triangle.swap"
        case .merge: return "arrow.triangle.merge"
        case .cherryPick: return "arrowshape.turn.up.right"
        case .pull: return "arrow.down.circle"
        case .branch: return "point.topleft.down.curvedto.point.bottomright.up"
        case .other: return "clock.arrow.circlepath"
        }
    }

    var tintHex: UInt32 {
        switch self {
        case .commit: return 0x10B981
        case .amend: return 0x0EA5E9
        case .reset: return 0xEF4444
        case .checkout: return 0x64748B
        case .rebase: return 0x8B5CF6
        case .merge: return 0x3B82F6
        case .cherryPick: return 0xF59E0B
        case .pull: return 0x06B6D4
        case .branch: return 0x14B8A6
        case .other: return 0x94A3B8
        }
    }

    static func classify(_ message: String) -> GitReflogActionKind {
        let lower = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("commit (amend)") { return .amend }
        if lower.hasPrefix("commit") { return .commit }
        if lower.hasPrefix("reset") { return .reset }
        if lower.hasPrefix("checkout") { return .checkout }
        if lower.hasPrefix("rebase") { return .rebase }
        if lower.hasPrefix("merge") { return .merge }
        if lower.hasPrefix("cherry-pick") { return .cherryPick }
        if lower.hasPrefix("pull") { return .pull }
        if lower.hasPrefix("branch") { return .branch }
        return .other
    }
}

struct GitReflogEntry: Identifiable, Hashable, Sendable {
    let id: String
    let hash: String
    let shortHash: String
    let selector: String
    let selectorIndex: Int
    let actionKind: GitReflogActionKind
    let actionTitle: String
    let message: String
    let commitSubject: String
    let authorName: String
    let actionDate: Date
    let refs: [GitRef]

    var detailText: String {
        if let colonIdx = message.firstIndex(of: ":") {
            let rest = message[message.index(after: colonIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { return rest }
        }
        return commitSubject.isEmpty ? message : commitSubject
    }

    func toCommit() -> GitCommit {
        GitCommit(
            hash: hash,
            shortHash: shortHash,
            parents: [],
            authorName: authorName,
            authorEmail: "",
            authorDate: actionDate,
            subject: commitSubject.isEmpty ? detailText : commitSubject,
            body: "",
            refs: refs
        )
    }
}
