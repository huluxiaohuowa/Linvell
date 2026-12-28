import AppKit
import CryptoKit
import SwiftUI
import struct LinvellCore.GitRepository

/// One catalog per process, one independent tab selection per editor window.
@MainActor
public final class LinvellGitHost: NSView {
    private static let shared: AppStore = {
        if Bundle.main.executableURL?.lastPathComponent == "xctest" {
            return AppStore(persistence:RepoStorePersistence(baseDirectory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        }
        return AppStore()
    }()
    private let store: AppStore
    private let session: WindowSession
    public var onRemoteDirectory: ((String,Bool) -> Void)?
    public var onRevealSidebar: (() -> Void)?
    public var onToggleSidebar: (() -> Void)?
    public var onNewEditor: ((String,UUID) -> Void)?
    public private(set) lazy var sidebarView: NSView = {
        let view = NSHostingView(rootView: EmbeddedWorkspace(store:store,session:session,sidebar:true))
        view.sizingOptions = []
        return view
    }()

    public static func applyTheme(dark:Bool,canvas:NSColor,panel:NSColor,foreground:NSColor,
                                  secondary:NSColor,accent:NSColor,selection:NSColor) {
        let editor = GitXTheme.editor
        editor.dark = dark
        editor.canvas = Color(nsColor:canvas)
        editor.panel = Color(nsColor:panel)
        editor.foreground = Color(nsColor:foreground)
        editor.secondary = Color(nsColor:secondary)
        editor.accent = Color(nsColor:accent)
        editor.selection = Color(nsColor:selection)
    }

    public var onCommand: ((String,String?) -> Void)?
    public var activePanel: GitEditorPanel? { session.editorPanel }
    public var editorBusy: Bool {
        get { session.editorBusy }
        set { session.editorBusy = newValue }
    }
    public func present(_ panel:GitEditorPanel,content:NSView) {
        session.editorContent = content
        session.editorPanel = panel
    }
    public func dismissPanel() { session.dismissPanel() }
    public func invoke(_ action:String,path:String? = nil) {
        guard !running,selectedPath != nil else { return }
        onCommand?(action,path.map(SSHGitRoute.path))
    }
    public func openRepositoryPath(_ path:String) {
        guard !running else { return }
        selectRepository(path)
    }
    private func selectRepository(_ path:String) {
        let root = WorktreePathHelper.canonicalPath(store.sshRoute?.wrap(path) ?? path)
        let repo = store.repositories.first(where:{ WorktreePathHelper.canonicalPath($0.path) == root })
            ?? SavedRepository(name:(root as NSString).lastPathComponent,path:root,groupId:nil)
        if !store.repositories.contains(where:{ $0.id == repo.id }) {
            store.repositories.append(repo)
            store.saveCatalog()
        }
        store.openRepository(repo.id,in:session)
    }
    public var onOpen: ((URL) -> Void)?
    public var canRelocate: ((String) -> Bool)?
    public var didRelocate: ((String,String?) -> Void)?

    public static func prepareCatalog(_ entries: [(path:String,name:String?,group:String?)],language:String) {
        let store = shared
        store.refreshSystemLanguage(AppLanguage(rawValue:language) ?? .systemDefault())
        guard store.repositories.isEmpty, !store.persistenceHasCatalog else { return }
        var seen = Set<String>()
        for entry in entries {
            let path = WorktreePathHelper.canonicalPath(entry.path)
            guard seen.insert(path).inserted else { continue }
            let group = entry.group.flatMap { $0.isEmpty ? nil : store.ensureGroup(named:$0).id }
            store.repositories.append(SavedRepository(name:entry.name ?? (path as NSString).lastPathComponent,path:path,groupId:group))
        }
        store.saveCatalog()
    }

    private static let remoteStores = NSMapTable<NSString,AppStore>.strongToWeakObjects()
    public convenience init(repository:GitRepository,language:String,sessionID:UUID? = nil) {
        guard let remote = repository.remote else { preconditionFailure() }
        let key = remote.host as NSString
        let store:AppStore
        if let existing = Self.remoteStores.object(forKey:key) { store = existing }
        else {
            let route = SSHGitRoute(repository,remote:remote)
            let name = SHA256.hash(data:Data(remote.host.utf8)).map { String(format:"%02x",$0) }.joined()
            let base = Bundle.main.executableURL?.lastPathComponent == "xctest"
                ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                : RepoStorePersistence.shared.baseDirectory.appendingPathComponent("SSH/"+name)
            store = AppStore(persistence:RepoStorePersistence(baseDirectory:base,route:route))
            Self.remoteStores.setObject(store,forKey:key)
        }
        store.refreshSystemLanguage(AppLanguage(rawValue:language) ?? .systemDefault())
        self.init(path:repository.usesCustomExecutor ? repository.directory : nil,store:store,sessionID:sessionID)
        guard !repository.usesCustomExecutor,let route = store.sshRoute else { return }
        Task { [weak self] in
            let result = try? await GitRunner.shared.run(args:["rev-parse","--show-toplevel"],in:route.wrap(repository.directory))
            guard let self,self.session.host === self else { return }
            let path = result?.stdout.trimmingCharacters(in:.newlines)
            if let path,path.hasPrefix("/") { self.selectRepository(path) }
            else { self.selectRepository(repository.directory) }
            self.session.resolvingRepository = false
        }
    }

    public convenience init(path: String?,sessionID: UUID? = nil) {
        self.init(path:path,store:Self.shared,sessionID:sessionID)
    }

    init(path: String?,store: AppStore,sessionID:UUID? = nil) {
        self.store = store
        if let sessionID,let requested = store.session(for:sessionID) {
            session = requested
        } else if store.primarySession.host == nil {
            session = store.primarySession
        } else {
            session = store.windowSessions[store.openNewWindow()]!
            session.isSidebarVisible = true
        }
        super.init(frame:.zero)
        session.host = self
        store.activeWindowId = session.id
        if path == nil && store.sshRoute != nil { session.resolvingRepository = true }
        else if let path { selectRepository(path) }
        else { session.selectedDestination = .dashboard }
        let view = NSHostingView(rootView: EmbeddedWorkspace(store:store,session:session))
        view.sizingOptions = []
        view.autoresizingMask = [.width,.height]
        view.frame = bounds
        addSubview(view)
    }
    required init?(coder: NSCoder) { fatalError() }

    public var selectedPath: String? {
        guard case let .repository(id) = session.selectedDestination else { return nil }
        return store.repositories.first { $0.id == id }.map { SSHGitRoute.path($0.path) }
    }
    private var model: RepositoryWorkspaceModel? {
        guard case let .repository(id) = session.selectedDestination,
              let repo = store.repositories.first(where:{ $0.id == id }) else { return nil }
        return store.workspaceModel(for:repo)
    }
    public var currentBranch:String { model?.statusSummary.currentBranch ?? "" }
    public var selectedFilePath:String? { model?.selectedFile?.path }
    public var fileIsStaged:Bool { model?.selectedFileIsStaged == true }
    public var commitHash: String? { model?.selectedCommit?.hash }
    public var running: Bool { editorBusy || store.hasBusyRepository(in:session) }
    public func showHistory() { dismissPanel(); model?.selectedTab = .history }
    public func showChanges() { dismissPanel(); model?.selectedTab = .changes }
    public func refresh() {
        session.moduleRevision += 1
        if let model { Task { await model.refreshAll() } }
        else { Task { await store.refreshAllStatuses() } }
    }
    public func shutdown() {
        dismissPanel()
        editorBusy = false
        onCommand = nil
        sidebarView.removeFromSuperview()
        session.resolvingRepository = false
        session.host = nil
        store.releaseEditor(session)
    }
    public nonisolated static func handleCredentialRequest() {
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "--gitx-credential",
              ProcessInfo.processInfo.environment["GITX_CREDENTIAL_DIR"] != nil else { return }
        MainActor.assumeIsolated { GitCredentials.run(args[2]) }
        exit(0)
    }
}

private struct EmbeddedWorkspace: View {
    let store: AppStore
    let session: WindowSession
    var sidebar = false
    var body: some View {
        Group {
            if session.resolvingRepository { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if sidebar { SidebarView() }
            else { MainView(session:session) }
        }
        .disabled(session.editorBusy && sidebar)
        .environment(store)
        .environment(session)
        .environment(\.appLanguage,store.settings.language)
        .environment(\.locale,store.settings.language.locale)
        .environment(\.colorScheme,GitXTheme.editor.dark ? .dark : .light)
        .foregroundStyle(GitXTheme.editor.foreground,GitXTheme.editor.secondary)
        .tint(GitXTheme.editor.accent)
    }
}

extension AppStore {
    // Explicit tear-offs use a real Linvell window, with its editor and activity bar.
    func presentWindow(_ id: UUID) {
        guard let session = session(for:id),case let .repository(repoID) = session.selectedDestination,
              let repo = repositories.first(where:{ $0.id == repoID }),
              let open = activeSession.host?.onNewEditor else {
            unregisterSecondarySession(id)
            return
        }
        open(SSHGitRoute.path(repo.path),id)
    }

    func presentSettings() { activeSession.showSettings = true }
}

extension LinvellGitHost {
    public func canPerformCommand(_ action: String) -> Bool {
        if action == "refreshGitRepository" { return true }
        guard let model,!model.isBusy else { return false }
        switch action {
        case "commitGitChanges": return model.selectedTab == .changes && model.canCommit
        case "stageGitChanges": return model.selectedTab == .changes && !model.unstagedFiles.isEmpty
        case "unstageGitChanges": return model.selectedTab == .changes && model.hasStagedChanges
        case "stageGitFile","unstageGitFile":
            return model.selectedTab == .changes && model.selectedFile != nil && model.selectedFileIsStaged == (action == "unstageGitFile")
        case "checkoutGitCommit","revertGitCommit","copyGitCommit": return model.selectedTab == .history && model.selectedCommit != nil
        case "compareGitCommits": return model.selectedTab == .history
        default: return true
        }
    }

    public func performCommand(_ action: String) -> Bool {
        if action == "refreshGitRepository" { refresh(); return true }
        guard let model,canPerformCommand(action) else { return true }
        switch action {
        case "openGitSettings": store.presentSettings()
        case "showGitChanges": showChanges()
        case "showGitCommitGraph": showHistory()
        case "showGitReferences","browseGitStashes":
            dismissPanel()
            model.branchesSubTab = action == "browseGitStashes" ? .stashes : .branches
            model.selectedTab = .branches
        case "createGitBranch": model.showCreateBranchSheet = true
        case "createGitTag": model.showCreateTagSheet = true
        case "stashGitChanges": model.showSaveStashSheet = true
        case "createGitWorktree": model.showCreateWorktreeSheet = true
        case "compareGitCommits":
            if let base = model.comparedCommitBase, let target = model.comparedCommitTarget {
                model.openCompare(base:.commit(base),target:.commit(target))
            } else { model.openDefaultCompare() }
        case "amendGitCommit":
            showChanges()
            Task { await model.toggleAmend(true) }
        case "showGitInFinder": NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:model.repository.path)])
        case "commitGitChanges": Task { await model.submitCommit() }
        case "stageGitChanges": Task { await model.stageAll() }
        case "unstageGitChanges": Task { await model.unstageAll() }
        case "stageGitFile","unstageGitFile":
            if let file = model.selectedFile {
                Task {
                    if action == "stageGitFile" { await model.stageFile(file) }
                    else { await model.unstageFile(file) }
                }
            }
        case "pullGitChanges": Task { await model.pull() }
        case "pushGitChanges": Task { await model.push() }
        case "fetchGitRepository": Task { await model.fetch() }
        case "copyGitCommit":
            if let hash = model.selectedCommit?.hash {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hash,forType:.string)
            }
        default: return false
        }
        return true
    }
}

extension LinvellGitHost {
    public func handleShortcut(_ event: NSEvent) -> Bool {
        guard !editorBusy,let window,window.isKeyWindow,window.attachedSheet == nil,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command,.control,.option,.shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (flags,key) {
        case (.command,"k"): session.showQuickSwitcher.toggle()
        case (.command,"1"): session.selectedDestination = .dashboard
        case (.command,"2"): session.selectedDestination = .globalStats
        case (.command,"\\"): onToggleSidebar?()
        case (.command,","): store.presentSettings()
        case (.command,"r"): if selectedPath != nil { invoke("refreshGitRepository") } else { refresh() }
        case ([.command,.option],"b"): store.showRepoRefDrawer.toggle(); if store.showRepoRefDrawer { onRevealSidebar?() }
        case ([.command,.shift],"["): store.selectAdjacentOpenTab(delta:-1,in:session)
        case ([.command,.shift],"]"): store.selectAdjacentOpenTab(delta:1,in:session)
        case (.control,"\t"): store.switchToPreviousRepository(in:session)
        case (.option,"1"): showChanges()
        case (.option,"2"): showHistory()
        case (.option,"3"): dismissPanel(); model?.selectedTab = .branches
        case (.option,"4"): dismissPanel(); model?.selectedTab = .stats
        default: return false
        }
        return true
    }
}
