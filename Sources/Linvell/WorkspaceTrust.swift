import AppKit
import LinvellCore

enum WorkspaceTrust {
    static var enforced = false
    static func key(_ location:WorkspaceSession) -> String {
        switch location {
        case .local(let path): return "workspaceTrust.local:"+path
        case .ssh(let host,let path): return "workspaceTrust.ssh:"+String(host.utf8.count)+":"+host+":"+path
        }
    }
    static func allowed(_ location:WorkspaceSession,defaults:UserDefaults = .standard) -> Bool {
        !enforced || defaults.bool(forKey:key(location))
    }
}

extension WorkspaceController {
    var trusted:Bool { locationForTools.map { WorkspaceTrust.allowed($0) } ?? true }
    func reviewTrustIfNeeded() {
        guard WorkspaceTrust.enforced,let location = locationForTools,
              UserDefaults.standard.object(forKey:WorkspaceTrust.key(location)) == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,self.locationForTools == location,self.window?.isVisible == true,
                  self.window?.attachedSheet == nil,!self.trusted else { return }
            self.workspaceTrust()
        }
    }
    @objc func workspaceTrust() {
        guard let location = locationForTools,let window else { return }
        let alert = ThemedAlert()
        alert.messageText = L.text("Workspace Trust…")
        alert.informativeText = location.title+"\n"+location.path+"\n\n"+L.text("Trust enables project tasks, language servers, agents, automatic plugin loading and scheduled Git fetches. Restricted mode is not a sandbox.")
        alert.addButton(withTitle:L.text("Restricted Mode"))
        alert.addButton(withTitle:L.text("Trust Folder"))
        alert.addButton(withTitle:L.text("Cancel"))
        alert.beginSheetModal(for:window) { response in
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            UserDefaults.standard.set(response == .alertSecondButtonReturn,forKey:WorkspaceTrust.key(location))
            let owners = (NSApp.delegate as? AppDelegate)?.workspaces ?? [self]
            for owner in owners where owner.locationForTools == location {
                owner.resetLanguageServices()
                if owner.trusted {
                    if let root = owner.root { owner.updateIgnoredFiles(for:root) }
                    owner.agentProjectDidChange()
                    owner.syncManagedPlugins()
                    if let doc = owner.current { owner.synchronizeLanguage(doc) }
                } else {
                    owner.managedPluginLoad = UUID(); owner.stopPlugins()
                    owner.languageStatus.stringValue = L.text("Restricted Mode")
                }
            }
        }
    }
}
