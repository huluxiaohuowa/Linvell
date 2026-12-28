import AppKit
import LinvellCore
import LinvellGitUI

extension GitWorkspace {
    static let selectionCommands:Set<String> = [
        "commitGitChanges","stageGitChanges","unstageGitChanges","stageGitFile","unstageGitFile",
        "compareGitCommits","copyGitCommit","checkoutGitCommit","revertGitCommit"
    ]
    var visibleGitHost: LinvellGitHost? {
        guard let gitHost,!gitHost.isHidden else { return nil }
        return gitHost
    }

    static func updateGitPalette() {
        LinvellGitHost.applyTheme(dark:Theme.isDark,canvas:Theme.canvas,panel:Theme.panel,
                                 foreground:Theme.foreground,secondary:Theme.secondary,
                                 accent:Theme.accent,selection:Theme.selection)
    }

    static func prepareGitCatalog() {
        updateGitPalette()
        let defaults = UserDefaults.standard
        let aliases = defaults.dictionary(forKey:"git.repositoryAliases") as? [String:String] ?? [:]
        let groups = defaults.dictionary(forKey:"git.repositoryGroups") as? [String:String] ?? [:]
        let archived = Set(defaults.stringArray(forKey:"git.archivedRepositories") ?? [])
        LinvellGitHost.prepareCatalog(GitRepositoryOrganization.locations().compactMap { location in
            guard case let .local(path) = location,!archived.contains(location.repositoryID),
                  FileManager.default.fileExists(atPath:(path as NSString).appendingPathComponent(".git")) else { return nil }
            return (path,aliases[location.repositoryID],groups[location.repositoryID])
        },language:L.language)
    }

    func installGitHost(sessionID:UUID?) {
        guard repository.remote == nil,gitHost == nil else { return }
        Self.prepareGitCatalog()
        var root = repository.root.standardizedFileURL
        while !FileManager.default.fileExists(atPath:root.appendingPathComponent(".git").path) {
            let parent = root.deletingLastPathComponent()
            guard parent.path != root.path else { break }
            root = parent
        }
        let host = LinvellGitHost(path:root.path == "/" ? nil : root.path,sessionID:sessionID)
        host.onOpen = onOpen
        host.canRelocate = onCanRemoveWorktree
        host.didRelocate = onWorktreeRelocated
        gitHost = host
        panelHost = host
        Theme.pin(host,in:self)
    }
}

extension WorkspaceController {
    var displayedGitHost: LinvellGitHost? {
        if let git = gitWorkspaceView,editors.arrangedSubviews.first === git { return git.visibleGitHost }
        if let overview = gitOverview,editors.arrangedSubviews.first === overview { return overview }
        return nil
    }

    func attachGitSidebar(_ host: LinvellGitHost) {
        if let existing = selectedGitTools,existing.panelHost !== host {
            existing.shutdown()
            existing.removeFromSuperview()
            selectedGitTools = nil
        }
        host.onCommand = { [weak self,weak host] action,path in
            guard let self,let host,self.displayedGitHost === host else { return }
            self.routeEditorGitCommand(action,path:path)
        }

        host.onRevealSidebar = { [weak self] in self?.showSidebar("git") }
        host.onToggleSidebar = { [weak self] in
            guard let self else { return }
            if self.sidebarKind == "git" { self.toggleSidebar() } else { self.showSidebar("git") }
        }
        host.onNewEditor = { path,id in
            guard let target = (NSApp.delegate as? AppDelegate)?.newWorkspace() else { return }
            target.setProject(URL(fileURLWithPath:path,isDirectory:true))
            target.openGitWorkspace(sessionID:id)
        }
        showSidebar("git")
    }

    // Keep the editor project intact when the selected repository is a submodule,
    // another worktree, or a repository opened from the project-free dashboard.
    func gitContext(for host:LinvellGitHost) -> GitWorkspace? {
        guard let path = host.selectedPath else { return nil }
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        let git:GitWorkspace
        if let primary = gitWorkspaceView,primary.gitHost === host,
           primary.repository.root.resolvingSymlinksInPath().path == url.path {
            git = primary
        } else if let existing = selectedGitTools,existing.panelHost === host,
                  existing.workspaceDirectory == url.path {
            git = existing
        } else {
            guard selectedGitTools?.running != true else { return nil }
            selectedGitTools?.shutdown()
            selectedGitTools?.removeFromSuperview()
            let repo = GitRepository(root:url)
            git = GitWorkspace(repository:repo,embedded:true)
            configureGit(git,repository:repo)
            git.panelHost = host
            selectedGitTools = git
            // Keep a window owner for AppKit sheets without presenting a second workspace.
            git.isHidden = true
            host.addSubview(git)
        }
        git.onOpenRepository = { [weak host] child in host?.openLocalRepository(child.directory) }
        git.onOpenWorktree = { [weak host] path in host?.openLocalRepository(path) }
        return git
    }

    @discardableResult func routeEditorGitCommand(_ action:String,path:String? = nil) -> Bool {
        guard let host = displayedGitHost else { return false }
        guard !host.running,window?.attachedSheet == nil else { return true }
        if action == "refreshGitRepository" {
            if let panel = host.activePanel,let git = gitContext(for:host) {
                if panel == .submodules { git.submodulePage?.reload() }
                else { git.reload() }
            }
            host.refresh()
            return true
        }
        if host.activePanel != nil && GitWorkspace.selectionCommands.contains(action) {
            guard let git = gitContext(for:host),git.canPerformMenuAction(action) else { return true }
            switch action {
            case "commitGitChanges": git.commitFromMenu()
            case "stageGitChanges": git.stageAllFromMenu()
            case "unstageGitChanges": git.unstageAllFromMenu()
            case "stageGitFile": git.stageFromMenu()
            case "unstageGitFile": git.unstageFromMenu()
            case "compareGitCommits": git.compareSelectedCommits()
            case "copyGitCommit": git.copyCommitFromMenu()
            case "checkoutGitCommit": git.checkoutCommitFromMenu()
            case "revertGitCommit": git.revertCommitFromMenu()
            default: break
            }
            return true
        }
        if host.performCommand(action) { return true }
        gitContext(for:host)?.performEditorCommand(action,path:path,host:host)
        return true
    }
}
