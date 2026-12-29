import AppKit
import SwiftUI
import Testing
@testable import LinvellGitUI

@MainActor
struct HistoryPaneTests {
    @Test func restoresSizesAndFocusByRepository() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: RepoStorePersistence(baseDirectory: root))
        let repo = SavedRepository(name: "One", path: root.path)
        let model = RepositoryWorkspaceModel(repository: repo, appStore: store)
        let saved = HistoryPaneLayout(focus: .secondOnly, graphFraction: 0.7, fileListWidth: 428)
        model.historyLayout = saved
        let reloaded = RepositoryWorkspaceModel(repository: repo, appStore: store)
        #expect(reloaded.historyLayout == saved)
        #expect(store.loadHistoryLayout(for: UUID()) == HistoryPaneLayout())
        reloaded.historyLayout.fileListWidth = nil
        #expect(store.loadHistoryLayout(for: repo.id).fileListWidth == nil)
        #expect(store.loadHistoryLayout(for: repo.id).graphFraction == 0.7)
    }

    @Test func ignoresInvalidSizesAndCleansUpLayout() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = RepoStorePersistence(baseDirectory: root)
        let id = UUID()
        persistence.saveHistoryLayout(.init(focus: .firstOnly, graphFraction: -1, fileListWidth: 9999), for: id)
        #expect(persistence.loadHistoryLayout(for: id) == HistoryPaneLayout(focus: .firstOnly))
        persistence.deleteHistoryLayout(for: id)
        #expect(persistence.loadHistoryLayout(for: id) == HistoryPaneLayout())
    }

    @Test func toolbarBetweenCompactAndRegularInBothLanguages() {
        for title in ["显示远程", "Show Remotes"] {
            func measure(_ size: GlassPillSize) -> CGSize {
                NSHostingView(rootView: GlassFilterTogglePill(
                    title: title, icon: "cloud", isOn: .constant(true), size: size
                ).fixedSize()).fittingSize
            }
            let compact = measure(.compact)
            let medium = measure(.medium)
            let regular = measure(.regular)
            #expect(compact.width < medium.width && medium.width < regular.width)
            #expect(compact.height < medium.height && medium.height < regular.height)
            #expect(medium.height == 30)
        }
    }

    @Test func switchingFocusKeepsScrollDraftAndNestedSplit() async throws {
        let state = FocusFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: FixtureView(state: state))
        window.contentView = host
        defer { window.contentView = nil }

        func scrollViews(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap { scrollViews($0) }
        }

        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            host.layoutSubtreeIfNeeded()
        }
        try await settle()
        let graph = try #require(scrollViews(host).first { $0.bounds.width > 850 })
        let editor = try #require(scrollViews(host).first { $0.documentView is NSTextView })
        let originalHeight = graph.bounds.height
        #expect(abs(originalHeight - 482) < 1)
        #expect(abs(editor.bounds.width - 460) < 1)
        graph.contentView.scroll(to: NSPoint(x: 0, y: 1088))
        graph.reflectScrolledClipView(graph.contentView)
        state.draft?.wrappedValue = "未应用的冲突草稿"
        try await settle()
        for focus: GlassSplitFocus in [.secondOnly, .both, .firstOnly, .both] {
            state.focus = focus
            try await settle()
            let current = scrollViews(host)
            #expect(current.contains { $0 === graph })
            #expect(current.contains { $0 === editor })
            #expect(state.draft?.wrappedValue == "未应用的冲突草稿")
            #expect(abs(graph.contentView.bounds.minY - 1088) < 1)
            #expect(abs(editor.bounds.width - 460) < 1)
            #expect(abs(graph.bounds.height - (focus == .firstOnly ? 700 : originalHeight)) < 1)
            #expect(abs(editor.bounds.height - (focus == .secondOnly ? 700 : 206)) < 1)
        }
    }
}

@MainActor
private final class FocusFixture: ObservableObject {
    @Published var focus: GlassSplitFocus = .both
    var draft: Binding<String>?
}

private struct FixtureView: View {
    @ObservedObject var state: FocusFixture
    var body: some View {
        GlassSplitView(axis: .vertical, sizing: .proportional(defaultFraction: 0.56),
                       focus: state.focus, preferredSize: .constant(0.7)) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<200, id: \.self) { row in
                        Text("Commit \\(row)").frame(maxWidth: .infinity).frame(height: 34)
                    }
                }
            }
        } second: {
            GlassSplitView(axis: .horizontal, sizing: .fixedFirst(defaultSize: 320),
                           preferredSize: .constant(428)) {
                Text("Files")
            } second: {
                DraftEditor(state: state)
            }
        }
        .frame(width: 900, height: 700)
    }
}

private struct DraftEditor: View {
    let state: FocusFixture
    @State private var draft = ""
    var body: some View {
        TextEditor(text: $draft).onAppear { state.draft = $draft }
    }
}

extension HistoryPaneTests {
    @Test func jumpsToVisibleAndFilteredCommits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: RepoStorePersistence(baseDirectory: root.appendingPathComponent("config")))
        let model = RepositoryWorkspaceModel(repository: SavedRepository(name: "History", path: root.path), appStore: store)
        _ = try await GitRunner.shared.run(args: ["init", "-b", "main"], in: root.path)
        for subject in ["first revision", "second revision"] {
            _ = try await GitRunner.shared.run(args: ["-c", "user.name=Test", "-c", "user.email=test@example.com",
                                                       "commit", "--allow-empty", "-m", subject], in: root.path)
        }
        await model.loadHistoryIfNeeded()
        let first = try #require(model.commits.last)
        #expect(first.subject == "first revision")
        model.selectedTab = .changes
        model.historyLayout.focus = .firstOnly
        await model.navigateToCommit(hash: first.shortHash)
        #expect(model.selectedTab == .history)
        #expect(model.historyLayout.focus == .both)
        #expect(model.historyJump?.hash == first.hash)
        #expect(model.locatedCommitOutsideGraph == nil)
        let previous = model.historyJump
        await model.navigateToCommit(hash: first.hash)
        #expect(previous != model.historyJump)

        model.historySearchQuery = "second"
        await model.loadHistory(reset: true)
        model.historyLayout.focus = .secondOnly
        await model.navigateToCommit(hash: first.hash)
        #expect(model.historyLayout.focus == .both)
        #expect(model.locatedCommitOutsideGraph?.hash == first.hash)
        #expect(model.historySearchQuery == "second")
        #expect(model.graphRows.count == 1)
        #expect(model.selectedCommit?.hash == first.hash)
        await model.loadHistory(reset: true, preserveSelection: true)
        #expect(model.locatedCommitOutsideGraph?.hash == first.hash)
        model.selectCommit(try #require(model.commits.first))
        #expect(model.historyJump == nil)
        #expect(model.locatedCommitOutsideGraph == nil)

        model.historyLayout.focus = .secondOnly
        model.toggleSecondCommitForComparison(first)
        #expect(model.isComparingTwoCommits)
        #expect(model.historyDetailPlaceholder == nil)
        model.historySearchQuery = "missing-commit-message"
        await model.loadHistory(reset: true)
        #expect(model.historyDetailPlaceholder == .noResults)
        #expect(!model.isComparingTwoCommits)
        #expect(model.selectedCommitFilePath == nil)
        #expect(model.historyLayout.focus == .secondOnly)
        model.historySearchQuery = ""
        await model.loadHistory(reset: true)
        #expect(model.historyDetailPlaceholder == nil)
        model.selectedCommit = nil
        #expect(model.historyDetailPlaceholder == .noSelection)
        model.selectUncommittedInHistory()
        #expect(model.historyDetailPlaceholder == nil)
    }

    @Test func repeatedJumpScrollsToTheSameLazyRow() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        func graph() -> some View {
            HistoryGraphScrollView(jump: HistoryJump(hash: "100")) {
                LazyVStack(spacing: 0) {
                    ForEach((0..<200).map(String.init), id: \.self) { hash in
                        Text(hash).frame(maxWidth: .infinity).frame(height: 34)
                    }
                }
            }.frame(width: 700, height: 300)
        }
        let host = NSHostingView(rootView: graph())
        window.contentView = host
        // Mount an actual window so SwiftUI receives layout transactions on CI.
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        func findScroll(in node: NSView) -> NSScrollView? {
            if let scroll = node as? NSScrollView { return scroll }
            for child in node.subviews {
                if let scroll = findScroll(in: child) { return scroll }
            }
            return nil
        }
        for attempt in 0..<2 {
            if attempt > 0 { host.rootView = graph() }
            host.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                if let scroll = findScroll(in: host), scroll.documentVisibleRect.contains(NSPoint(x: 10, y: 3417)) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let scroll = try #require(findScroll(in: host))
            #expect(scroll.documentVisibleRect.contains(NSPoint(x: 10, y: 3417)))
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(scroll.documentVisibleRect.minY < 1)
        }
    }
}
