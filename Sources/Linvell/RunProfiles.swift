import AppKit
import LinvellCore

struct RunProfile: Codable {
    let name: String,command: String,directory: String,environment: String

    func invocation() throws -> String {
        var result = ""
        if !directory.isEmpty { result = "cd -- "+RunTasks.directoryExpression(directory)+" && " }
        var assignments: [String] = []
        for part in environment.split(separator:"\n") {
            let kv = part.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
            guard kv.count == 2,String(kv[0]).range(of:"^[A-Za-z_][A-Za-z0-9_]*$",options:.regularExpression) != nil else { throw GitError.command(L.text("Use one NAME=value per line.")) }
            assignments.append(SSHRemote.quote(String(part)))
        }
        if assignments.isEmpty { return result+command }
        return result+"/usr/bin/env "+assignments.joined(separator:" ")+" /bin/sh -c "+SSHRemote.quote(command)
    }
}

extension RunWorkspace {
    private var profileKey: String { "runProfiles."+(remote?.host ?? "")+"|"+directory }
    var profiles: [RunProfile] {
        get { (try? JSONDecoder().decode([RunProfile].self,from:UserDefaults.standard.data(forKey:profileKey) ?? Data())) ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue),forKey:profileKey) }
    }
    func addProfiles() {
        for item in presets.itemArray where item.representedObject is RunProfile { presets.menu?.removeItem(item) }
        for profile in profiles {
            let item = NSMenuItem(title:"▷ "+profile.name,action:nil,keyEquivalent:"")
            item.representedObject = profile; presets.menu?.addItem(item)
        }
    }
    @objc func configureRun() {
        let existing = presets.selectedItem?.representedObject as? RunProfile
        let alert = ThemedAlert(); alert.messageText = L.text("Run Configuration")
        alert.informativeText = L.text("Saved locally for this project. Use one NAME=value per line. Do not store secrets.")
        let name = NSTextField(string:existing?.name ?? ""),cmd = NSTextField(string:existing?.command ?? command.stringValue)
        let cwd = NSTextField(string:existing?.directory ?? ""),env = NSTextView()
        env.isRichText = false; env.string = existing?.environment ?? ""; env.font = Theme.terminalFont
        let scroll = ResponsiveScrollView(); scroll.documentView = env; scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(equalToConstant:76).isActive = true
        let box = NSView(frame:NSRect(x:0,y:0,width:430,height:246))
        var views: [NSView] = []
        for (key,view) in [("Name",name as NSView),("Interpreter, script and arguments",cmd),("Working directory",cwd),("Environment",scroll)] {
            views.append(Theme.label(key,size:12)); views.append(view)
        }
        Theme.pin(Theme.stack(views,orientation:.vertical,spacing:4),in:box)
        alert.accessoryView = box
        alert.addButton(withTitle:L.text("Save")); alert.addButton(withTitle:L.text("Cancel"))
        if existing != nil { alert.addButton(withTitle:L.text("Delete")) }
        let choice = alert.runModal()
        if choice == .alertThirdButtonReturn,let existing {
            profiles.removeAll { $0.name == existing.name }; addProfiles(); presets.selectItem(at:0); command.stringValue = ""; return
        }
        guard choice == .alertFirstButtonReturn,!name.stringValue.isEmpty,!cmd.stringValue.isEmpty else { return }
        let item = RunProfile(name:name.stringValue,command:cmd.stringValue,directory:cwd.stringValue,environment:env.string)
        do {
            command.stringValue = try item.invocation()
            profiles = profiles.filter { $0.name != item.name && $0.name != existing?.name }+[item]
            addProfiles(); presets.selectItem(at:presets.numberOfItems-1)
        } catch { NSApp.presentError(error) }
    }
}
