import UniformTypeIdentifiers
import AppKit
import LinvellCore

final class PreferencesController: NSWindowController {
    let updates: UpdateManager
    weak var workspaceOwner: WorkspaceController?
    let detail = Surface(Theme.canvas)
    let navigation = Surface(Theme.panel)
    var category = 0
    var buttons: [NSButton] = []
    var statusLabel: NSTextField?
    var statusTimer: Timer?
    private weak var opacityValueLabel: NSTextField?
    init(owner: WorkspaceController? = nil,updates: UpdateManager = .shared) {
        self.updates = updates; self.workspaceOwner = owner
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:650),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        window.title = L.text("Linvell Settings"); window.minSize = NSSize(width:780,height:610); window.center(); window.isReleasedWhenClosed = false
        ThemedWindow.install(window)
        super.init(window:window)
        let stack = Theme.stack([navigation,detail],spacing:0); stack.alignment = .top
        Theme.pin(stack,in:window.contentView!)
        navigation.widthAnchor.constraint(equalToConstant:174).isActive = true
        navigation.heightAnchor.constraint(equalTo:stack.heightAnchor).isActive = true; detail.heightAnchor.constraint(equalTo:stack.heightAnchor).isActive = true
        let heading = Theme.label("SETTINGS",size:11,color:Theme.secondary,weight:.semibold)
        var rows: [NSView] = [heading]
        for (index,entry) in [("paintpalette","Appearance"),("textformat","Editor"),("keyboard","Vim"),("icloud","Sync"),("arrow.triangle.2.circlepath","Updates"),("puzzlepiece.extension","Plugins")].enumerated() {
            let b = NSButton(title:L.text(entry.1),image:NSImage(systemSymbolName:entry.0,accessibilityDescription:nil)!,target:self,action:#selector(selectCategory(_:)))
            b.tag = index; b.isBordered = false; b.imagePosition = .imageLeading; b.alignment = .left; b.font = .systemFont(ofSize:13)
            b.heightAnchor.constraint(equalToConstant:31).isActive = true; buttons.append(b); rows.append(b)
        }
        rows.append(NSView()); rows.append(Theme.label("Linvell \(UpdateManager.currentVersion)",size:11,color:Theme.secondary))
        Theme.pin(Theme.stack(rows,orientation:.vertical,spacing:7),in:navigation,inset:16)
        render()
        NotificationCenter.default.addObserver(self,selector:#selector(pluginsChanged),name:PluginMenus.changed,object:owner)
        NotificationCenter.default.addObserver(self,selector:#selector(preferencesUpdated),name:PreferencesSync.didApply,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(updateStatusChanged),name:UpdateManager.changed,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(languageApplied),name:L.changed,object:nil)
        statusTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in
            guard let self else { return }; self.statusLabel?.stringValue = self.category == 3 ? PreferencesSync.shared.status : self.updates.status
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self); statusTimer?.invalidate() }
    @objc private func selectCategory(_ sender: NSButton) { category = sender.tag; render() }
    func showUpdates() { category = 4; render(); showWindow(nil); window?.makeKeyAndOrderFront(nil) }
    @objc private func updateStatusChanged() { if category == 4 { render() } }
    @objc private func languageApplied() {
        window?.title = L.text("Linvell Settings"); L.apply(to:navigation)
        for (index,title) in ["Appearance","Editor","Vim","Sync","Updates","Plugins"].enumerated() { buttons[index].title = L.text(title) }
        render()
    }
    @objc private func pluginsChanged() { if category == 5 { render() } }
    @objc private func preferencesUpdated() {
        navigation.refreshTheme(); detail.refreshTheme(); render()
    }
    private func render() {
        detail.subviews.forEach { $0.removeFromSuperview() }; statusLabel = nil
        buttons.forEach { $0.contentTintColor = $0.tag == category ? Theme.accent : Theme.secondary }
        let title = ["Appearance","Editor","Vim","iCloud Sync","Updates","Plugins"][category]
        let subtitle = ["A workspace that feels like your own.","Comfortable text, deliberate defaults.","A native engine, built one behavior at a time.","Your preferences, across your Macs.","Stay current, on your terms.","Configure the plugins loaded in this workspace."][category]
        var rows: [NSView] = [Theme.label(title,size:24,weight:.semibold),Theme.label(subtitle,size:14,color:Theme.secondary)]
        switch category {
        case 0:
            let opacity = NSSlider(value:Double(WorkspaceGlass.opacity),minValue:0,maxValue:100,target:self,action:#selector(opacityChanged(_:)))
            opacity.isContinuous = true
            opacity.widthAnchor.constraint(equalToConstant:180).isActive = true
            opacity.setAccessibilityLabel(L.text("Workspace opacity"))
            let percentage = Theme.label("\(WorkspaceGlass.opacity)%",size:13,color:Theme.secondary)
            percentage.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
            percentage.alignment = .right
            percentage.widthAnchor.constraint(equalToConstant:44).isActive = true
            opacityValueLabel = percentage
            rows.append(settingRow("Workspace opacity",Theme.stack([opacity,percentage],spacing:8)))
            rows.append(text("Adjusts how much background shows through the file explorer, welcome view, and editor. macOS Reduce Transparency takes priority."))
            rows.append(section("STARTUP"))
            let startup = Theme.choiceButton()
            startup.addItems(withTitles:[L.text("Empty window"),L.text("Restore last workspace")])
            startup.selectItem(at:WorkspaceSession.shouldRestore ? 1 : 0); startup.target = self; startup.action = #selector(startupChanged(_:))
            rows.append(settingRow("On startup",startup))
            rows.append(text("Restore the last local project or SSH folder. Files and folders opened from Finder always take priority."))
            rows.append(check("Restore project tabs",key:"restoreProjectTabs"))
            rows.append(check("Pin parent folders while scrolling",key:"pinExplorerFolders"))
            let hidden = NSButton(checkboxWithTitle:L.text("Show hidden files and folders"),target:self,action:#selector(hiddenItemsChanged(_:)))
            hidden.state = ExplorerVisibility.showsHidden ? .on : .off
            hidden.font = .systemFont(ofSize:14)
            rows.append(hidden)
            rows.append(Theme.stack([Theme.actionButton("Choose Background…",target:self,action:#selector(backgroundImage)),
                Theme.actionButton("Clear Background",target:self,action:#selector(clearBackground))]))
            for (title,key) in [("Background blur","backgroundBlur"),("Background opacity","backgroundOpacity")] {
                let slider = NSSlider(value:UserDefaults.standard.object(forKey:key) as? Double ?? 12,minValue:0,maxValue:50,target:self,action:#selector(backgroundSlider(_:)))
                slider.identifier = NSUserInterfaceItemIdentifier(key); slider.isContinuous = false
                slider.widthAnchor.constraint(equalToConstant:180).isActive = true
                rows.append(settingRow(title,slider))
            }
            rows.append(section("INTERFACE LANGUAGE"))
            let language = Theme.choiceButton()
            language.addItems(withTitles:[L.text("Follow macOS"),"English","简体中文"])
            let choices = ["system","en","zh-Hans"]
            language.selectItem(at:choices.firstIndex(of:UserDefaults.standard.string(forKey:L.languageKey) ?? "system") ?? 0)
            language.target = self; language.action = #selector(languageChanged(_:))
            rows.append(settingRow("Language",language))
            rows.append(text("Language changes apply immediately. You can also choose its language in macOS System Settings → General → Language & Region → Applications."))
            rows.append(section("COLOR THEME"))
            rows.append(NSButton(title:L.text("Import from VS Code…"),target:workspaceOwner,action:#selector(WorkspaceController.importCode)))
            if let name = UserDefaults.standard.string(forKey:"codeTitle") {
                rows.append(NSButton(title:(Theme.imported == nil ? "" : "✓ ")+name,target:self,action:#selector(selectImported)))
            }
            rows.append(check("Follow macOS light and dark appearance",key:"followSystemTheme"))
            if let selected = Theme.pluginTheme?.1 { rows.append(text(L.text("Plugin Theme")+": "+selected.title)) }
            let profiles = Theme.Profile.allCases
            for start in stride(from:0,to:profiles.count,by:2) {
                var tiles: [NSView] = []
                for profile in profiles[start..<min(start+2,profiles.count)] {
                    let b = ThemePreview(profile:profile,target:self,action:#selector(themeSelected(_:))); b.tag = Theme.Profile.allCases.firstIndex(of:profile)!
                    tiles.append(b)
                }
                let row = Theme.stack(tiles,spacing:16); row.distribution = .fillEqually; rows.append(row)
            }
        case 1:
            rows.append(section("SAVING"))
            rows.append(check("Automatically save changes",key:"autoSave"))
            rows.append(text("Save existing local and remote files after a short pause. New untitled files still need Save As. External-change conflicts stop automatic saving."))
            rows.append(section("TYPOGRAPHY"))
            let selected = PreferencesSync.value("editorFontFamily"),options = EditorFonts.installedMonospace(selected:selected)
            let font = Theme.choiceButton()
            for option in options { font.addItem(withTitle:option.title); font.lastItem?.representedObject = option.value }
            let resolved = selected == "SF Mono" ? selected : EditorFonts.resolve(selected,size:14)?.fontName ?? selected
            if let index = options.firstIndex(where:{ $0.value == resolved || $0.value == selected }) { font.selectItem(at:index) }
            font.identifier = NSUserInterfaceItemIdentifier("editorFontFamily"); font.target = self; font.action = #selector(popupChanged(_:))
            let all = Theme.actionButton("All Fonts…",target:self,action:#selector(showAllFonts))
            rows.append(settingRow("Font family",Theme.stack([font,all],spacing:8)))
            rows.append(text("The list includes installed monospace fonts. All Fonts opens the macOS font chooser; the terminal keeps a monospace font."))
            let size = Theme.choiceButton(); size.addItems(withTitles:(11...30).map(String.init))
            size.selectItem(withTitle:String(Int(Theme.fontSize))); size.identifier = NSUserInterfaceItemIdentifier("editorFontSize"); size.target = self; size.action = #selector(popupChanged(_:))
            rows.append(settingRow("Font size",size))
            for (title,key) in [("Terminal font","terminal"),("Preview font","preview")] {
                let family = Theme.choiceButton(),point = Theme.choiceButton()
                let choices = key == "terminal" ? options.map(\.value) : ["System","Georgia","Helvetica Neue","Menlo","Palatino","PingFang SC","Songti SC"]
                family.addItems(withTitles:choices); point.addItems(withTitles:(11...30).map(String.init))
                for (control,suffix) in [(family,"Family"),(point,"Size")] {
                    let name = key+"Font"+suffix
                    control.identifier = NSUserInterfaceItemIdentifier(name)
                    control.selectItem(withTitle:PreferencesSync.value(name)); control.target = self; control.action = #selector(popupChanged(_:))
                }
                rows.append(settingRow(title,Theme.stack([family,point])))
            }
            rows.append(check("Use project Python in new terminals",key:"terminalProjectPython"))
            rows.append(section("LAYOUT & INDENTATION"))
            rows.append(check("Show line numbers",key:"lineNumbers")); rows.append(check("Relative line numbers",key:"relativeLineNumbers")); rows.append(check("Wrap long lines",key:"wordWrap")); rows.append(check("Show Minimap",key:"showMinimap"))
            for (title,key) in [("Sticky headings","stickyHeaders"),("Color bracket pairs","bracketColors"),("Show color swatches","colorSwatches"),("Show inline hints","inlineHints")] {
                rows.append(check(title,key:key))
            }
            rows.append(check("Show indentation guides",key:"indentGuides"))
            rows.append(check("Indent with spaces",key:"useSpaces"))
            let tabs = Theme.choiceButton(); tabs.addItems(withTitles:["2","4","8"]); tabs.selectItem(withTitle:PreferencesSync.value("tabWidth")); tabs.identifier = NSUserInterfaceItemIdentifier("tabWidth"); tabs.target = self; tabs.action = #selector(popupChanged(_:))
            rows.append(settingRow("Tab width",tabs))
            let sample = Theme.label("let idea = \"Make something thoughtful.\"",size:Theme.fontSize,color:Theme.accent)
            sample.font = Theme.editorFont; rows.append(sample)
        case 2:
            rows.append(section("MODAL EDITING")); rows.append(check("Enable Vim mode",key:"vimEnabled"))
            rows.append(text("Normal, Insert, Visual, Visual Line and Visual Block modes support common motions, multiple selections, changes, copy/paste and undo. Use v, V or Control-V for visual selection."))
            rows.append(section("COMPATIBILITY"))
            rows.append(text("The Swift Vim engine supports composed operators, text objects, registers, repeat and normal/insert macro recording. Full compatibility, mappings, Vim regular expressions, Vimscript and Vim9 remain in development."))
            rows.append(text("Press Escape to return to Normal mode. Terminal input is always sent to the shell."))
        case 3:
            rows.append(section("ICLOUD DRIVE"))
            let enabled = NSButton(checkboxWithTitle:L.text("Sync preferences with iCloud Drive"),target:self,action:#selector(syncChanged(_:))); enabled.state = PreferencesSync.shared.enabled ? .on : .off; rows.append(enabled)
            let state = text(PreferencesSync.shared.status); statusLabel = state; rows.append(state)
            let now = Theme.actionButton("Sync Now",target:self,action:#selector(syncNow)); rows.append(Theme.stack([now,NSView()]))
            rows.append(section("WHAT SYNCs".uppercased()))
            rows.append(text("Color theme, font family and size, line numbers, wrapping, indentation and Vim mode. Changes to different settings are merged independently."))
            rows.append(section("STAYS ON THIS MAC"))
            rows.append(text("Documents, recovery snapshots, project paths, terminal environment and credentials. iCloud Drive must be enabled in macOS System Settings."))
        case 5:
            rows.append(Theme.actionButton("Manage Plugins…",target:self,action:#selector(managePlugins)))
            let sessions = workspaceOwner?.pluginSessions.values.sorted { $0.package.manifest.name < $1.package.manifest.name } ?? []
            if sessions.isEmpty { rows.append(text("Load a plugin to configure its native settings.")) }
            for session in sessions where !(session.package.manifest.settings ?? []).isEmpty {
                let button = Theme.actionButton(session.package.manifest.name,target:self,action:#selector(openPluginSettings(_:)))
                button.identifier = .init(session.package.manifest.id); rows.append(button)
            }
        default:
            rows.append(section(updates.supportsSelfUpdates ? "GITHUB RELEASES" : "HOMEBREW")); rows.append(Theme.label(L.format("Installed: %@",UpdateManager.currentVersion),size:14))
            for (tag,title,value) in [(0,"Automatically check for updates",updates.automaticChecks),(1,"Automatically download verified updates",updates.automaticDownloads),(2,"Install downloaded updates when Linvell quits",updates.automaticInstall),(3,"Include preview releases",updates.includePreviews)] {
                if !updates.supportsSelfUpdates && tag != 0 { continue }
                let b = NSButton(checkboxWithTitle:L.text(title),target:self,action:#selector(updatePreferenceChanged(_:))); b.tag = tag; b.state = value ? .on : .off; b.font = .systemFont(ofSize:14); rows.append(b)
            }
            rows.append(section("STATUS")); let state = text(updates.status); statusLabel = state; rows.append(state)
            let check = Theme.actionButton("Check Now",target:self,action:#selector(checkUpdate)); check.isEnabled = !updates.busy
            if let command = updates.installationSource.upgradeCommand {
                let copy = Theme.actionButton("Copy Upgrade Command",target:self,action:#selector(copyUpgradeCommand))
                rows.append(Theme.stack([check,copy,NSView()]))
                let value = text(command); value.isSelectable = true; rows.append(value)
                rows.append(text("Use Homebrew to upgrade this installation. Linvell will not download or replace the app itself."))
                rows.append(text("Homebrew updates are checked every six hours. Run the upgrade command in Terminal to install a newer version."))
            } else {
                let download = Theme.actionButton("Download Update",target:self,action:#selector(downloadUpdate)); download.isEnabled = !updates.busy && updates.offer != nil
                let install = Theme.actionButton("Install and Restart",target:self,action:#selector(installUpdate)); install.isEnabled = !updates.busy && updates.prepared != nil
                rows.append(Theme.stack([check,download,install,NSView()]))
                rows.append(text("Checks run every six hours. Downloads require a matching checksum and Linvell signing identity. Installation waits for normal quit, including unsaved-document prompts, and retains the previous app for recovery."))
                rows.append(text("Update preferences apply to this Mac and are not synchronized through iCloud. Automatic download and installation are off by default."))
            }
        }
        rows.append(NSView())
        let scroll = ResponsiveScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false; scroll.borderType = .noBorder
        let document = SettingsDocument(); document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document
        Theme.pin(scroll,in:detail)
        let stack = Theme.stack(rows,orientation:.vertical,spacing:12); Theme.pin(stack,in:document,inset:24)
        document.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive = true
        document.heightAnchor.constraint(greaterThanOrEqualTo:scroll.contentView.heightAnchor).isActive = true
    }
    private func section(_ title: String) -> NSTextField { Theme.label(title,size:11,color:Theme.secondary,weight:.semibold) }
    private func text(_ value: String) -> NSTextField { let l = NSTextField(wrappingLabelWithString:L.text(value)); l.font = .systemFont(ofSize:13); l.textColor = Theme.liveSecondary; return l }
    private func settingRow(_ title: String,_ control: NSView) -> NSStackView { Theme.stack([Theme.label(title,size:14),NSView(),control]) }
    private func check(_ title: String,key: String) -> NSButton {
        let b = NSButton(checkboxWithTitle:L.text(title),target:self,action:#selector(checkChanged(_:))); b.identifier = NSUserInterfaceItemIdentifier(key)
        if key == "terminalProjectPython" { b.state = UserDefaults.standard.bool(forKey:key) ? .on : .off; return b }
        b.state = PreferencesSync.value(key) == "true" ? .on : .off; b.font = .systemFont(ofSize:14); return b
    }
    @objc private func backgroundImage() {
        let open = NSOpenPanel(); open.allowedContentTypes = [.image]
        if open.runModal() == .OK,let file = open.url {
            UserDefaults.standard.set(file.path,forKey:"editorWallpaper"); PreferencesSync.shared.changed()
        }
    }
    @objc private func clearBackground() { UserDefaults.standard.removeObject(forKey:"editorWallpaper"); PreferencesSync.shared.changed() }
    @objc private func backgroundSlider(_ sender: NSSlider) {
        guard let key = sender.identifier?.rawValue else { return }
        UserDefaults.standard.set(sender.doubleValue,forKey:key); PreferencesSync.shared.changed()
    }
    @objc private func managePlugins() { workspaceOwner?.showPluginManager() }
    @objc private func openPluginSettings(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue,let session = workspaceOwner?.pluginSessions[id] { workspaceOwner?.openPluginSettings(session) }
    }
    @objc private func selectImported() {
        Theme.preview = nil; Theme.pluginTheme = nil
        UserDefaults.standard.set(true,forKey:"useCodePalette")
        Theme.imported = Theme.loadPalette()
        try? workspaceOwner?.installedPluginStore.selectTheme(plugin:nil,id:nil)
        PreferencesSync.shared.changed()
    }
    @objc private func themeSelected(_ sender: NSButton) { Theme.selectProfile(Theme.Profile.allCases[sender.tag],store:workspaceOwner?.installedPluginStore ?? .shared) }
    @objc private func opacityChanged(_ sender: NSSlider) {
        let opacity = Int(sender.doubleValue.rounded())
        guard opacity != WorkspaceGlass.opacity else { return }
        WorkspaceGlass.setOpacity(opacity)
        opacityValueLabel?.stringValue = "\(opacity)%"
    }
    @objc private func hiddenItemsChanged(_ sender: NSButton) {
        ExplorerVisibility.setShowsHidden(sender.state == .on)
    }
    @objc private func popupChanged(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue,let title = sender.titleOfSelectedItem else { return }
        let value = (sender.selectedItem?.representedObject as? String) ?? title
        UserDefaults.standard.set(value,forKey:key); PreferencesSync.shared.changed()
    }
    @objc private func showAllFonts() {
        let manager = NSFontManager.shared; manager.target = self; manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(Theme.editorFont,isMultiple:false); manager.orderFrontFontPanel(self)
    }
    @objc func changeFont(_ sender: NSFontManager) {
        let font = sender.convert(Theme.editorFont)
        UserDefaults.standard.set(font.fontName,forKey:"editorFontFamily"); PreferencesSync.shared.changed()
    }
    @objc private func checkChanged(_ sender: NSButton) {
        if let key = sender.identifier?.rawValue { UserDefaults.standard.set(sender.state == .on,forKey:key); PreferencesSync.shared.changed() }
    }
    @objc private func syncChanged(_ sender: NSButton) { PreferencesSync.shared.enabled = sender.state == .on; statusLabel?.stringValue = PreferencesSync.shared.status }
    @objc private func syncNow() { PreferencesSync.shared.sync(); statusLabel?.stringValue = PreferencesSync.shared.status }
    @objc private func languageChanged(_ sender: NSPopUpButton) {
        UserDefaults.standard.set(["system","en","zh-Hans"][sender.indexOfSelectedItem],forKey:L.languageKey)
        L.configureLaunchLanguage(); NotificationCenter.default.post(name:L.changed,object:nil)
    }
    @objc private func startupChanged(_ sender: NSPopUpButton) {
        UserDefaults.standard.set(sender.indexOfSelectedItem == 0 ? "empty" : "restore",forKey:WorkspaceSession.startupKey)
    }
    @objc private func updatePreferenceChanged(_ sender: NSButton) {
        let value = sender.state == .on
        switch sender.tag { case 0: updates.automaticChecks = value; case 1: updates.automaticDownloads = value; case 2: updates.automaticInstall = value; default: updates.includePreviews = value }
    }
    @objc private func copyUpgradeCommand() {
        guard let command = updates.installationSource.upgradeCommand else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command,forType:.string)
    }
    @objc private func checkUpdate() { updates.check() }
    @objc private func downloadUpdate() { updates.download() }
    @objc private func installUpdate() { updates.requestInstall() }
}

private final class SettingsDocument: NSView { override var isFlipped: Bool { true } }

final class ThemePreview: NSButton {
    private var tracking:NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event:NSEvent) { setPreview(profile) }
    override func mouseExited(with event:NSEvent) { if Theme.preview == profile { setPreview(nil) } }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        if newWindow == nil && Theme.preview == profile { setPreview(nil) }
        super.viewWillMove(toWindow:newWindow)
    }
    private func setPreview(_ value:Theme.Profile?) {
        Theme.preview = value
        (target as? PreferencesController)?.workspaceOwner?.applyTheme()
    }
    let profile: Theme.Profile
    init(profile: Theme.Profile,target: AnyObject,action: Selector) {
        self.profile = profile; super.init(frame:.zero); self.target = target; self.action = action; isBordered = false
        setAccessibilityLabel(L.text(profile.rawValue)); heightAnchor.constraint(equalToConstant:76).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx:2,dy:2), palette = profile.colors
        Theme.color(palette[0]).setFill(); NSBezierPath(roundedRect:r,xRadius:10,yRadius:10).fill()
        let samples: [(String,SourceTokenKind)] = [("let",.keyword),(" hue: Color",.type),(" = ",.comment),("\"Glass\"",.string)]
        let font = NSFont.monospacedSystemFont(ofSize:11,weight:.regular)
        var x = r.minX+12
        for (text,kind) in samples {
            let hex = Theme.syntaxHex(kind,palette:palette,profile:profile)
            let attributes: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:Theme.color(hex)]
            let word = text as NSString
            word.draw(at:NSPoint(x:x,y:r.maxY-33),withAttributes:attributes)
            x += word.size(withAttributes:attributes).width
        }
        let selected = profile == Theme.profile && Theme.pluginTheme == nil && Theme.imported == nil
        let title = L.text(profile.rawValue) + (selected ? "   ✓" : "")
        (title as NSString).draw(at:NSPoint(x:14,y:10),withAttributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium),.foregroundColor:Theme.color(palette[2])])
        (selected ? Theme.accent : Theme.secondary.withAlphaComponent(0.25)).setStroke()
        let path = NSBezierPath(roundedRect:r,xRadius:10,yRadius:10); path.lineWidth = selected ? 2 : 1; path.stroke()
    }
}
