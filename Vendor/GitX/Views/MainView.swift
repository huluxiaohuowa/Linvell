import AppKit
import SwiftUI

struct MainView: View {
    let session: WindowSession
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var overviewScroll = ScrollActivityTracker()
    @State private var statsScroll = ScrollActivityTracker()

    var body: some View {
        @Bindable var bindableStore = store
        @Bindable var bindableSession = session

        ZStack {
            GitXTheme.canvasBackground(scheme:scheme)
            VStack(spacing: 0) {
                if session.openTabRepoIds.count > 1 {
                    ActiveRepoTabBar().disabled(session.editorBusy)
                }

                ZStack {
                    Group {
                        switch session.selectedDestination {
                        case .dashboard:
                            GlobalDashboardView(scrollTracker: overviewScroll)
                        case .globalStats:
                            StatsDashboardView(mode: .global, scrollTracker: statsScroll)
                        case let .repository(id):
                            if let repo = store.repositories.first(where: { $0.id == id }) {
                                RepositoryWorkspaceView(model: store.workspaceModel(for: repo))
                                    .id(repo.id)
                            } else {
                                GlobalDashboardView(scrollTracker: overviewScroll)
                            }
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    if session.selectedDestination == .dashboard || session.selectedDestination == .globalStats {
                        VStack {
                            Spacer()
                            FloatingGlassDock(
                                selection: $bindableSession.selectedDestination,
                                scrollTracker: session.selectedDestination == .globalStats ? statsScroll : overviewScroll
                            ) {
                                store.addLocalRepositoryPanel()
                            }
                            .padding(.bottom, 18)
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }

            if let drag = store.activeTabDrag,
               drag.hoveredTargetSessionId == session.id,
               drag.sourceSessionId != session.id {
                let draggedName = store.repositories.first(where: { $0.id == drag.repoId })?.name ?? lang.t("仓库", "Repository")
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(hex: 0x3B82F6), lineWidth: 2.5)
                    .padding(3)
                    .overlay(alignment: .top) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line.compact")
                                .font(.system(size: 11, weight: .bold))
                            Text(lang.t("松手将「\(draggedName)」移入此窗口", "Drop to move \"\(draggedName)\" into this window"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color(hex: 0x3B82F6), in: Capsule(style: .continuous))
                        .shadow(color: Color(hex: 0x3B82F6).opacity(0.35), radius: 10, x: 0, y: 4)
                        .padding(.top, 52)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(25)
            }

            if session.showQuickSwitcher {
                QuickSwitcherOverlay()
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(20)
            }

            if store.activeSession.id == session.id, let toast = store.toast {
                VStack {
                    ToastOverlay(toast: toast)
                        .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(30)
            }
        }
        .background(WindowAccessor(sessionId: session.id, store: store))
        .sheet(isPresented: store.activeSession.id == session.id ? $bindableStore.showCloneSheet : .constant(false)) {
            CloneRepoSheet()
        }
        .sheet(isPresented: store.activeSession.id == session.id ? $bindableStore.showScanSheet : .constant(false)) {
            ScanReposSheet()
        }
        .sheet(isPresented: store.activeSession.id == session.id ? $bindableStore.showSourcetreeImportSheet : .constant(false)) {
            SourcetreeImportSheet()
        }
        .sheet(isPresented: store.activeSession.id == session.id ? $bindableStore.showNewGroupSheet : .constant(false)) {
            NewGroupSheet()
        }
        .sheet(isPresented:$bindableSession.showSettings) {
            VStack(spacing:0) {
                SettingsView()
                HStack {
                    Spacer()
                    Button(lang.t("完成","Done")) { session.showSettings = false }
                        .keyboardShortcut(.defaultAction)
                }.padding(12)
            }
            .background(GitXTheme.editor.canvas)
        }
        .task {
            await store.bootstrap()
        }
    }
}

private final class WindowAccessorNSView: NSView {
    var onWindowAttached: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onWindowAttached?(window)
        }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let sessionId: UUID
    let store: AppStore

    func makeNSView(context: Context) -> WindowAccessorNSView {
        let view = WindowAccessorNSView()
        view.onWindowAttached = { window in
            store.registerWindow(window, for: sessionId)
        }
        DispatchQueue.main.async {
            if let window = view.window {
                store.registerWindow(window, for: sessionId)
            }
        }
        return view
    }

    func updateNSView(_ nsView: WindowAccessorNSView, context: Context) {
        nsView.onWindowAttached = { window in
            store.registerWindow(window, for: sessionId)
        }
        DispatchQueue.main.async {
            if let window = nsView.window {
                store.registerWindow(window, for: sessionId)
            }
        }
    }
}
