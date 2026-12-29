import AppKit
import LinvellCore

extension WorkspaceController {
    var locationForTools: WorkspaceSession? {
        if let remoteConnection { return .ssh(host:remoteConnection.host,path:remoteDirectory) }
        return root.map { .local(path:$0.url.path) }
    }

    func extraCommands() -> [PickerOption] {
        [("Search Open Tabs",#selector(searchTabs)),("Wrap Tabs",#selector(toggleWrapping)),
         ("Local History…",#selector(showHistory)),("Workspace Trust…",#selector(workspaceTrust)),
         ("Language Services…",#selector(showLanguageTools)),("Import from VS Code…",#selector(importCode))]
            .map { title,action in PickerOption(title:L.text(title),detail:"Linvell") { [weak self] in _ = self?.perform(action) } }
    }
    func tabOptions() -> [PickerOption] {
        documents.map { doc in
            PickerOption(title:doc.displayName,detail:doc.remote?.path ?? doc.fileURL?.path ?? "",fileURL:doc.fileURL) { [weak self,weak doc] in
                if let doc,self?.documents.contains(where:{ $0 === doc }) == true { self?.activate(doc) }
            }
        }
    }
    @objc func searchTabs() {
        guard let window else { return }
        picker = QuickPicker(title:L.text("Search Open Tabs"),options:tabOptions(),owner:window,compact:true)
    }
    func omni(_ raw:String,done:@escaping ([PickerOption])->Void) {
        let query = String(raw.dropFirst()).trimmingCharacters(in:.whitespaces)
        func filtered(_ items:[PickerOption]) -> [PickerOption] {
            items.filter { ProjectFiles.matches(query,$0.title+" "+$0.detail) }
        }
        switch raw.first {
        case ">": done(filtered(commandOptions()))
        case "@": done(filtered(textSymbols()))
        case "^": done(filtered(tabOptions()))
        case "~": done(filtered(SSHConfig.hosts().map { host in
            PickerOption(title:host,detail:"SSH") { [weak self] in self?.connectToSSH(host) }
        }))
        case "!":
            guard trusted else { done([PickerOption(title:L.text("Workspace Trust…"),detail:"") { [weak self] in self?.workspaceTrust() }]); return }
            let agent = agentWorkspace
            var items = (agent?.filtered ?? []).map { session in
                PickerOption(title:session.title,detail:session.cwd) { [weak self,weak agent] in
                    guard let self,let agent,self.agentWorkspace === agent else { return }
                    self.showAgents(); agent.focusSession(session.id)
                }
            }
            items.append(PickerOption(title:L.text("Agents"),detail:query) { [weak self] in
                self?.showAgents(); self?.agentWorkspace?.findSessions(query)
            })
            done(filtered(items))
        case "%","#":
            guard let location = locationForTools else { done([]); return }
            let remote = remoteConnection, project = URL(fileURLWithPath:location.path)
            if raw.first == "#" && query.isEmpty {
                done([PickerOption(title:L.text("Search Project…"),detail:"#") { [weak self] in self?.projectSearch() }]); return
            }
            let overrides = searchOverrides(root:location.path,host:remote?.host)
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                do {
                    let items:[PickerOption]
                    if raw.first == "%" {
                        let repo = try GitRepositoryOrganization.repository(location)
                        let rows = try repo.run(["for-each-ref","--format=%(refname:short)%09%(subject)","refs/heads","refs/remotes"])
                        items = rows.split(separator:"\n").compactMap { row in
                            let fields = row.components(separatedBy:"\t"), name = fields[0]
                            guard ProjectFiles.matches(query,name) else { return nil }
                            return PickerOption(title:name,detail:L.text("Copy branch name")+" · "+fields.dropFirst().joined()) { [weak self] in
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(name,forType:.string)
                                self?.status.stringValue = L.text("Copied branch name")+" · "+name
                            }
                        }
                    } else {
                        let matches = try ToolSidebar.lookup(query,project:project,exact:false,remote:remote.map { ($0,location.path) },overrides:overrides).get().0
                        items = matches.map { match in
                            PickerOption(title:match.title,detail:match.detail,fileURL:match.url) { [weak self] in
                                self?.openCodeFile(match.url.path,remote:remote) { [weak self] in self?.selectSearchMatch(match) }
                            }
                        }
                    }
                    DispatchQueue.main.async { [weak self] in if self?.locationForTools == location { done(items) } }
                } catch { DispatchQueue.main.async { [weak self] in self?.status.stringValue = error.localizedDescription; done([]) } }
            }
        default:
            let modes = [(">","Command Palette"),("@","Document Symbols"),("#","Search Project…"),(":","Go to Line"),("^","Search Open Tabs"),("~","SSH configuration"),("!","Agents"),("%","Git branches · Copy name")]
            done(filtered(modes.map { prefix,name in
                PickerOption(title:prefix+"   "+L.text(name),detail:"⌘P") { [weak self] in self?.quickOpenWithPrefix(prefix) }
            }))
        }
    }
    func quickOpenWithPrefix(_ prefix:String) {
        pendingPrefix = prefix
        quickOpen()
    }
}
