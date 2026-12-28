import AppKit
import Observation

@Observable
@MainActor
final class WindowSession: Identifiable {
    @ObservationIgnored weak var host: LinvellGitHost?
    let id: UUID
    let isPrimary: Bool

    var openTabRepoIds: [UUID]
    var pinnedTabRepoIds: Set<UUID>
    var recentRepoIds: [UUID]
    var isSidebarVisible: Bool
    var editorPanel: GitEditorPanel?
    var editorContent: NSView?
    var resolvingRepository = false
    var editorBusy = false
    var moduleRevision = 0
    func dismissPanel() {
        editorPanel = nil
        editorContent = nil
    }
    var showSettings = false
    var showQuickSwitcher: Bool = false

    private var onVisitRepository: ((UUID) -> Void)?

    var selectedDestination: NavigationDestination {
        didSet {
            if oldValue != selectedDestination { dismissPanel() }
            if case let .repository(repoId) = selectedDestination {
                onVisitRepository?(repoId)
            }
        }
    }

    init(
        id: UUID = UUID(),
        isPrimary: Bool,
        selectedDestination: NavigationDestination = .dashboard,
        openTabRepoIds: [UUID] = [],
        pinnedTabRepoIds: Set<UUID> = [],
        recentRepoIds: [UUID] = [],
        isSidebarVisible: Bool = true
    ) {
        self.id = id
        self.isPrimary = isPrimary
        self.selectedDestination = selectedDestination
        self.openTabRepoIds = openTabRepoIds
        self.pinnedTabRepoIds = pinnedTabRepoIds
        self.recentRepoIds = recentRepoIds
        self.isSidebarVisible = isSidebarVisible
    }

    func bindVisitHandler(_ handler: @escaping (UUID) -> Void) {
        self.onVisitRepository = handler
    }

    func displayTitle(in repositories: [SavedRepository]) -> String {
        switch selectedDestination {
        case .dashboard:
            return L10n.t("全局总览", "Overview")
        case .globalStats:
            return L10n.t("数据统计", "Statistics")
        case let .repository(repoId):
            return repositories.first(where: { $0.id == repoId })?.name ?? L10n.t("仓库窗口", "Repository")
        }
    }

    func previousRepositoryName(in repositories: [SavedRepository]) -> String? {
        let validIds = Set(repositories.map(\.id))
        let currentId: UUID?
        if case let .repository(id) = selectedDestination {
            currentId = id
        } else {
            currentId = nil
        }
        guard let prevId = recentRepoIds.first(where: { $0 != currentId && validIds.contains($0) }) else {
            return nil
        }
        return repositories.first(where: { $0.id == prevId })?.name
    }
}
