import AppKit
import LinvellCore

struct CodeImport {
    var values:[String:Any] = [:]
    var keys:[String:String] = [:]
    var colors:[Int]?
    var title = ""
    var dark = false
    static let commands = ["workbench.action.quickOpen":"quickOpen","workbench.action.showCommands":"commandPalette",
        "workbench.action.files.save":"save","workbench.action.files.saveAll":"saveAll","workbench.action.files.openFile":"openFile",
        "workbench.action.closeActiveEditor":"closeCurrent","actions.find":"find","editor.action.startFindReplaceAction":"replaceInFile",
        "workbench.action.findInFiles":"projectSearch","workbench.action.terminal.toggleTerminal":"toggleTerminal",
        "editor.action.revealDefinition":"definitionCommand","workbench.action.toggleSidebarVisibility":"toggleSidebar",
        "workbench.action.gotoSymbol":"documentSymbols","workbench.action.nextEditor":"selectNextTab","workbench.action.previousEditor":"selectPreviousTab"]
    static func shortcut(_ value:String) -> (String,NSEvent.ModifierFlags)? {
        var parts = value.lowercased().split(separator:"+").map(String.init)
        guard let key = parts.popLast(),key.count == 1,key.utf8.count == 1 else { return nil }
        var flags:NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "cmd": flags.insert(.command)
            case "ctrl": flags.insert(.control)
            case "alt","option": flags.insert(.option)
            case "shift": flags.insert(.shift)
            default: return nil
            }
        }
        guard flags.contains(.command) || flags.contains(.control) else { return nil }
        return (key,flags)
    }
    mutating func read(_ data:Data,name:String) throws {
        guard data.count <= 8*1024*1024 else { throw CocoaError(.fileReadTooLarge) }
        let json = try JSONSerialization.jsonObject(with:data,options:.json5Allowed)
        if let bindings = json as? [[String:Any]] {
            for row in bindings where row["when"] == nil {
                if let command = row["command"] as? String,let action = Self.commands[command],
                   let key = (row["mac"] ?? row["key"]) as? String,Self.shortcut(key) != nil { keys[action] = key }
            }
            return
        }
        guard let dict = json as? [String:Any] else { throw CocoaError(.fileReadCorruptFile) }
        if let names = dict["editor.fontFamily"] as? String {
            for family in names.components(separatedBy:",") {
                let family = family.trimmingCharacters(in:CharacterSet(charactersIn:" '\""))
                if let font = EditorFonts.resolve(family,size:14) { values["editorFontFamily"] = font.fontName; break }
            }
        }
        if let size = dict["editor.fontSize"] as? Int,(11...30).contains(size) { values["editorFontSize"] = size }
        if let tab = dict["editor.tabSize"] as? Int,[2,4,8].contains(tab) { values["tabWidth"] = tab }
        if let wrap = dict["editor.wordWrap"] as? String { values["wordWrap"] = wrap != "off" }
        if let lines = dict["editor.lineNumbers"] as? String { values["lineNumbers"] = lines != "off"; values["relativeLineNumbers"] = lines == "relative" }
        if let value = dict["editor.insertSpaces"] as? Bool { values["useSpaces"] = value }
        if let value = dict["editor.minimap.enabled"] as? Bool { values["showMinimap"] = value }
        if let theme = dict["workbench.colorTheme"] as? String,let match = Theme.Profile.allCases.first(where:{ $0.rawValue.caseInsensitiveCompare(theme) == .orderedSame }) { values["theme"] = match.rawValue }
        guard let map = (dict["colors"] ?? dict["workbench.colorCustomizations"]) as? [String:Any] else { return }
        func rgb(_ value:Any?) -> Int? {
            guard let hex = value as? String,hex.first == "#",[7,9].contains(hex.count) else { return nil }
            return Int(hex.dropFirst().prefix(6),radix:16)
        }
        guard let bg = rgb(map["editor.background"]) else { return }
        dark = (bg >> 16)*3 + ((bg >> 8)&255)*6 + (bg&255) < 1280
        title = dict["name"] as? String ?? name
        var palette = (dark ? Theme.Profile.dark : .light).colors.map { Int($0) }
        for (index,key) in ["editor.background","sideBar.background","editor.foreground","descriptionForeground","focusBorder","terminal.ansiMagenta","terminal.ansiYellow","editor.selectionBackground"].enumerated() {
            if let color = rgb(map[key]) { palette[index] = color }
        }
        for rule in dict["tokenColors"] as? [[String:Any]] ?? [] {
            guard let settings = rule["settings"] as? [String:Any],let color = rgb(settings["foreground"]) else { continue }
            let scopes = (rule["scope"] as? [String]) ?? [rule["scope"] as? String ?? ""]
            for scope in scopes {
                if scope.hasPrefix("keyword") { palette[5] = color }
                if scope.hasPrefix("constant.numeric") { palette[6] = color }
                if scope.hasPrefix("entity.name.function") { palette[4] = color }
            }
        }
        colors = palette
    }
    static func applyKeys(_ bar:NSMenu) {
        let items = bar.items.flatMap { $0.submenu?.items ?? [] }
        for (action,value) in (UserDefaults.standard.dictionary(forKey:"codeShortcuts") as? [String:String] ?? [:]).sorted(by:{ $0.key < $1.key }) {
            guard let (key,flags) = shortcut(value),let item = items.first(where:{ $0.representedObject as? String == action }),
                  !items.contains(where:{ $0 !== item && $0.keyEquivalent == key && $0.keyEquivalentModifierMask == flags }) else { continue }
            item.keyEquivalent = key; item.keyEquivalentModifierMask = flags
        }
    }
}

extension WorkspaceController {
    @objc func importCode() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = L.text("Choose VS Code settings.json, keybindings.json or a JSON color theme.")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Code/User")
        guard panel.runModal() == .OK else { return }
        do {
            var plan = CodeImport()
            for file in panel.urls { try plan.read(Data(contentsOf:file,options:.mappedIfSafe),name:file.deletingPathExtension().lastPathComponent) }
            let alert = ThemedAlert(); alert.messageText = L.text("Import from VS Code…")
            let summary = plan.values.keys.sorted()+plan.keys.keys.sorted().map { $0+"  "+(plan.keys[$0] ?? "") }+(plan.colors == nil ? [] : [plan.title])
            alert.informativeText = summary.isEmpty ? L.text("No compatible settings found.") : summary.joined(separator:"\n")
            alert.addButton(withTitle:L.text("Cancel"))
            if !summary.isEmpty { alert.addButton(withTitle:L.text("Import")) }
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            let defaults = UserDefaults.standard
            for (key,value) in plan.values { defaults.set(value,forKey:key) }
            if !plan.keys.isEmpty {
                defaults.set(plan.keys,forKey:"codeShortcuts")
                (NSApp.delegate as? AppDelegate)?.buildMenus()
            }
            if plan.values["theme"] != nil || plan.colors != nil {
                Theme.pluginTheme = nil
                defaults.set(false,forKey:"followSystemTheme")
                defaults.set(plan.colors != nil,forKey:"useCodePalette")
                if let colors = plan.colors {
                    defaults.set(colors,forKey:"codePalette"); defaults.set(plan.title,forKey:"codeTitle"); defaults.set(plan.dark,forKey:"codeDark")
                }
                Theme.imported = Theme.loadPalette()
                try installedPluginStore.selectTheme(plugin:nil,id:nil)
            }
            PreferencesSync.shared.changed()
        } catch { show(error) }
    }
}
