import Foundation
import Testing
@testable import LinvellGitUI

@MainActor
struct RefDrawerLayoutTests {
    @Test func preferredWidthSurvivesTabChangesAndReloadUntilReset() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: RepoStorePersistence(baseDirectory: root))
        let repo = SavedRepository(name: "Demo", path: root.path)
        let model = RepositoryWorkspaceModel(repository: repo, appStore: store)
        model.historyLayout.fileListWidth = 304
        model.historyLayout.refDrawerWidth = 384
        model.selectedTab = .changes
        #expect(model.historyLayout.refDrawerWidth == 384)
        model.historyLayout.refDrawerWidth = 320
        model.selectedTab = .history
        #expect(model.historyLayout.refDrawerWidth == 320)
        #expect(store.loadHistoryLayout(for: UUID()).refDrawerWidth == nil)

        let restored = RepositoryWorkspaceModel(repository: repo, appStore: store)
        #expect(restored.historyLayout.refDrawerWidth == 320)
        restored.historyLayout.refDrawerWidth = nil
        #expect(store.loadHistoryLayout(for: repo.id) == HistoryPaneLayout(fileListWidth: 304))
    }

    @Test func oldAndOutOfRangePreferences() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = RepoStorePersistence(baseDirectory: root)
        let id = UUID()
        let old = Data(#"{"focus":"both","graphFraction":0.6}"#.utf8)
        let layout = try JSONDecoder().decode(HistoryPaneLayout.self, from: old)
        #expect(layout.refDrawerWidth == nil)
        #expect(layout.graphFraction == 0.6)
        for (width, expected) in [(-1, nil), (0, nil), (90, 172), (490, 420)] as [(CGFloat, CGFloat?)] {
            storage.saveHistoryLayout(.init(refDrawerWidth: width), for: id)
            #expect(storage.loadHistoryLayout(for: id).refDrawerWidth == expected)
        }
    }

    @Test func narrowWorkspaceReservesSpaceForBothTabs() {
        let metrics = WorkspaceLayoutMetrics.self
        #expect(metrics.refDrawerWidth(for: 700) == 172)
        #expect(metrics.refDrawerWidth(for: 800) == 184)
        #expect(metrics.refDrawerWidth(for: 1000) == 216)
        #expect(metrics.refDrawerLimit(for: 660) == 172)
        #expect(metrics.refDrawerLimit(for: 1200) == 420)
        for width: CGFloat in [700, 760, 840, 900, 1100] {
            let limit = metrics.refDrawerLimit(for: width)
            let remaining = width - metrics.refDrawerLeadingPadding - limit - metrics.refDrawerSpacing
            #expect((172...420).contains(limit))
            #expect(remaining >= metrics.changesLeftMinWidth + metrics.changesRightMinWidth + 12 + 16)
            #expect(remaining >= metrics.historyDetailLeftMinWidth + metrics.historyDetailRightMinWidth + 12 + 16)
        }
    }
}
