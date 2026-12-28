import AppKit
import LinvellCore
import LinvellGitUI

extension GitWorkspace {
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
        host.onTools = { [weak self] path in
            guard let self else { return }
            if URL(fileURLWithPath:path).resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path {
                self.showEditorTools()
            } else {
                self.onOpenToolsForRepository?(path)
            }
        }
        gitHost = host
        returnToGit.isHidden = false
        Theme.pin(host,in:self)
        nativeWorkspace?.isHidden = true
    }

    @objc func returnToGitWorkspace() {
        guard let gitHost,!running else { return }
        nativeWorkspace?.isHidden = true
        gitHost.isHidden = false
        onGitSidebar?(true)
        gitHost.refresh()
    }

    func showEditorTools() {
        guard let host = visibleGitHost else { return }
        host.isHidden = true
        onGitSidebar?(false)
        nativeWorkspace?.isHidden = false
        reload()
    }

    /// Never run a command against a hidden selection in the editor's original repository.
    func routeGitMenu(_ action: String) -> Bool {
        guard let host = visibleGitHost else { return false }
        if host.performCommand(action) { return true }
        guard let path = host.selectedPath else { return true }
        if URL(fileURLWithPath:path).resolvingSymlinksInPath().path != repository.root.resolvingSymlinksInPath().path {
            onOpenToolsForRepository?(path)
            return true
        }
        showEditorTools()
        if let hash = host.commitHash,action == "checkoutGitCommit" || action == "revertGitCommit" {
            openOperation(action == "checkoutGitCommit" ? "Checkout Commit" : "Revert Commit",values:["Revision":hash])
            return true
        }
        return false
    }
}

extension WorkspaceController {
    var displayedGitHost: LinvellGitHost? {
        if let git = gitWorkspaceView,editors.arrangedSubviews.first === git { return git.visibleGitHost }
        if let overview = gitOverview,editors.arrangedSubviews.first === overview { return overview }
        return nil
    }

    func attachGitSidebar(_ host: LinvellGitHost) {
        // The native split view owns resizing and visibility for every activity.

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

    func openLocalGitTools(_ path:String) {
        let url = URL(fileURLWithPath:path,isDirectory:true).resolvingSymlinksInPath()
        if root?.url.path != url.path { setProject(url) }
        guard root?.url.path == url.path else { return }
        gitWorkspace()
        gitWorkspaceView?.showEditorTools()
    }
}
