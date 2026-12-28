import Foundation

enum InteractiveRebaseAction: String, CaseIterable, Identifiable, Hashable, Sendable {
    case pick
    case reword
    case edit
    case squash
    case fixup
    case drop

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .pick: return "Pick"
        case .reword: return "Reword"
        case .edit: return "Edit"
        case .squash: return "Squash"
        case .fixup: return "Fixup"
        case .drop: return "Drop"
        }
    }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .pick: return lang.t("保留 (Pick)", "Pick")
        case .reword: return lang.t("改写信息 (Reword)", "Reword")
        case .edit: return lang.t("暂停编辑 (Edit)", "Edit")
        case .squash: return lang.t("合并保留信息 (Squash)", "Squash")
        case .fixup: return lang.t("合并丢弃信息 (Fixup)", "Fixup")
        case .drop: return lang.t("删除 (Drop)", "Drop")
        }
    }

    func description(in lang: AppLanguage) -> String {
        switch self {
        case .pick: return lang.t("原样保留此提交", "Keep this commit as-is")
        case .reword: return lang.t("保留改动并修改提交信息", "Keep changes and edit message")
        case .edit: return lang.t("在此提交处暂停以便编辑", "Pause at this commit for editing")
        case .squash: return lang.t("合并到上一条并保留提交信息", "Meld into previous commit keeping message")
        case .fixup: return lang.t("合并到上一条并丢弃提交信息", "Meld into previous commit discarding message")
        case .drop: return lang.t("移除此提交", "Remove this commit")
        }
    }

    var icon: String {
        switch self {
        case .pick: return "checkmark.circle"
        case .reword: return "pencil.line"
        case .edit: return "pause.circle"
        case .squash: return "arrow.up.to.line.compact"
        case .fixup: return "arrow.up.circle"
        case .drop: return "trash"
        }
    }

    var tintHex: UInt32 {
        switch self {
        case .pick: return 0x10B981
        case .reword: return 0x3B82F6
        case .edit: return 0xF59E0B
        case .squash: return 0x8B5CF6
        case .fixup: return 0x06B6D4
        case .drop: return 0xEF4444
        }
    }

    var meldsIntoPrevious: Bool {
        self == .squash || self == .fixup
    }
}

struct InteractiveRebaseEntry: Identifiable, Hashable, Sendable {
    var id: String { commit.hash }
    let commit: GitCommit
    var action: InteractiveRebaseAction = .pick
    var customMessage: String? = nil

    var originalFullMessage: String {
        let body = commit.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? commit.subject : "\(commit.subject)\n\n\(body)"
    }

    var effectiveMessage: String {
        let trimmed = customMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? originalFullMessage : trimmed
    }
}

struct InteractiveRebaseRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let baseRef: String
    let baseDisplayName: String
    let isRootRebase: Bool

    init(baseRef: String, baseDisplayName: String, isRootRebase: Bool = false) {
        self.baseRef = baseRef
        self.baseDisplayName = baseDisplayName
        self.isRootRebase = isRootRebase
    }
}

struct InteractiveRebaseSnapshot: Equatable, Sendable {
    let head: String
    let headRef: String
    let baseRef: String?
    let baseCommit: String?
}

struct InteractiveRebasePlan: Equatable, Sendable {
    let snapshot: InteractiveRebaseSnapshot
    let entries: [InteractiveRebaseEntry]
    let autoStash: Bool
}

enum InteractiveRebaseOutcome: Equatable, Sendable {
    case completed
    case pausedForConflict
    case pausedForEdit
}
