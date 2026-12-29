import AppKit
import LinvellCore

struct EditorIndentation {
    let width: Int
    let usesTabs: Bool
    var unit: String { usesTabs ? "\t" : String(repeating:" ",count:width) }
    static var preference: EditorIndentation {
        EditorIndentation(width:max(1,Int(PreferencesSync.value("tabWidth")) ?? 4),usesTabs:PreferencesSync.value("useSpaces") != "true")
    }
    static func detect(_ text: String) -> EditorIndentation? {
        let fallback = preference
        var tabs = 0,spaces = 0,previous = 0
        var steps: [Int:Int] = [:]
        for line in text.split(separator:"\n",maxSplits:2000).prefix(2000) {
            let leading = line.prefix { $0 == " " || $0 == "\t" }
            guard leading.count < line.count else { continue }
            if leading.first == "\t" { tabs += 1 }
            if leading.first == " " { spaces += 1 }
            let step = leading.count-previous
            if [2,4,8].contains(step) { steps[step,default:0] += 1 }
            previous = leading.count
        }
        if tabs > spaces { return EditorIndentation(width:fallback.width,usesTabs:true) }
        guard spaces > 0 else { return nil }
        let width = [2,4,8].max { steps[$0,default:0] < steps[$1,default:0] } ?? fallback.width
        return EditorIndentation(width:steps[width,default:0] > 0 ? width : fallback.width,usesTabs:false)
    }
}

final class OpenDocument: NSObject, NSTextStorageDelegate {
    let buffer: DocumentBuffer
    let storage = NSTextStorage()
    let vim = VimEngine()
    let lines: LineIndex
    let syntax = EditorSyntaxState()
    var detectedIndentation: EditorIndentation?
    var previewURL: URL?
    var inlineHints: [Int:String] = [:]
    var codeDiagnostics: [CodeDiagnostic] = []
    var markdownPreview = false
    var remote: RemoteDocument?
    var externalChange = false
    var lastScroll: DocumentScrollAnchor?
    var lastSelections: [NSRange]?
    var fileURL: URL? { previewURL ?? buffer.url }
    var displayName: String { remote.map { URL(fileURLWithPath:$0.path).lastPathComponent } ?? previewURL?.lastPathComponent ?? buffer.url?.lastPathComponent ?? L.text("Untitled") }
    var isMarkdown: Bool { ["md","markdown","mdown"].contains(fileURL?.pathExtension.lowercased() ?? "") }
    var isHTML: Bool { ["html","htm"].contains(fileURL?.pathExtension.lowercased() ?? "") }
    var supportsPreview: Bool { isMarkdown || isHTML }
    init(_ buffer: DocumentBuffer,lines: LineIndex? = nil) {
        self.buffer = buffer; self.lines = lines ?? LineIndex(buffer.text); previewURL = nil; detectedIndentation = buffer.url == nil ? nil : EditorIndentation.detect(buffer.text); super.init()
        storage.setAttributedString(NSAttributedString(string:buffer.text)); storage.delegate = self
    }
    init(previewURL: URL) {
        buffer = DocumentBuffer(); lines = LineIndex(""); self.previewURL = previewURL; super.init()
    }
    static func load(_ url: URL) throws -> OpenDocument {
        if FilePreview.kind(for:url) != nil { return OpenDocument(previewURL:url) }
        do { return OpenDocument(try DocumentBuffer(url:url)) }
        catch DocumentError.unsupportedEncoding { return OpenDocument(previewURL:url) }
    }
    func textStorage(_ textStorage: NSTextStorage,didProcessEditing editedMask: NSTextStorageEditActions,range editedRange: NSRange,changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        // Vim, multi-edit, refactor and native input all pass through this shared
        // delegate. Never carry old hidden offsets across a text replacement.
        for manager in textStorage.layoutManagers.compactMap({ $0 as? FoldingLayoutManager }) where !manager.hidden.isEmpty { manager.hidden = [] }
        let old = NSRange(location:editedRange.location,length:editedRange.length-delta)
        let value = (textStorage.string as NSString).substring(with:editedRange)
        syntax.simpleEdit = nil; inlineHints.removeAll()
        if old.length == 0,editedRange.location > 0,value.utf8.count < 128,
           value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) {
            let ns = textStorage.string as NSString
            let line = ns.lineRange(for:editedRange)
            if line.length < 8192,ns.substring(with:line).unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || " _.,=+-;\n\t".unicodeScalars.contains($0)
            }),ns.substring(with:NSRange(location:line.location,length:editedRange.location-line.location)).contains(where:{ $0.isLetter }) {
                syntax.simpleEdit = (editedRange,delta)
            }
        }
        lines.apply(range:old,replacement:value)
    }
}

final class EditorTextView: NSTextView {
    override class var isCompatibleWithResponsiveScrolling: Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.urls(sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.urls(sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !FileDrop.urls(sender.draggingPasteboard).isEmpty || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.urls(sender.draggingPasteboard).isEmpty ? super.performDragOperation(sender) : FileDrop.perform(sender,in:window)
    }
    var codeDismiss: (() -> Void)?
    var codeAction: ((String,Int?) -> Void)?
    var reviewAction: (() -> Void)?
    var completionKey: ((NSEvent) -> Bool)?
    var codeHoverDismiss: (() -> Void)?
    var hoverGeneration = UUID()
    var hoverAnchor = NSPoint.zero
    var hoverOffset: Int?
    var hoverWork: DispatchWorkItem?
    var codeTracking: NSTrackingArea?
    weak var finder: EditorFind?
    var document: OpenDocument?
    var indentation: EditorIndentation { document?.detectedIndentation ?? .preference }
    var vimEnabled = false
    var statusChanged: (() -> Void)?
    var pluginSnippet: PluginSnippetCursor?
    var pluginSnippetOwner: UUID?
    var exCommand: ((String) -> Void)?
    var applyingVim = false
    var selectionHistory: [[NSValue]] = []
    private var extraSelections: [NSRange]?
    var visualAnchor: Int?
    var visualHead: Int?
    let visualMotion = VimEngine()
    var multiPending = "",multiCount = "",multiOperatorCount = 1
    var replacedCharacters: [(Int,String,Int)] = []
    var editingSelections: [NSRange] { extraSelections ?? selectedRanges.map(\.rangeValue) }
    func applySelections(_ ranges: [NSRange]) {
        let values = MultiEdit.normalized(ranges)
        guard !values.isEmpty else { return }
        if values.count > 1 && values.contains(where: { $0.length == 0 }) {
            super.setSelectedRange(values[0]); extraSelections = values
        } else { extraSelections = nil; selectedRanges = values.map(NSValue.init(range:)) }
        needsDisplay = true
    }
    func setSelections(_ values: [NSRange]) {
        selectionHistory.append(editingSelections.map(NSValue.init(range:)))
        if selectionHistory.count > 100 { selectionHistory.removeFirst() }
        applySelections(values)
    }
    func undoSelection() { if let previous = selectionHistory.popLast() { applySelections(previous.map(\.rangeValue)) } }
    func clearExtraSelections() { extraSelections = nil; needsDisplay = true }
    func synchronizeNativeSelection() {
        if let extraSelections,selectedRange() != extraSelections[0] { clearExtraSelections() }
        if vimEnabled {
            document?.vim.cursor = selectedRange().location
            // NSTextView invalidates a thin caret; our wider block needs its old area repainted.
            if document?.vim.mode == .normal { needsDisplay = true }
        }
    }
    private func moveMultipleCarets(_ event: NSEvent) -> Bool {
        guard editingSelections.count > 1,[123,124,125,126].contains(event.keyCode),event.modifierFlags.intersection([.command,.control,.option]).isEmpty,let document else { return false }
        let ns = string as NSString,backward = event.keyCode == 123 || event.keyCode == 126
        let ranges = editingSelections.map { range -> NSRange in
            let from = backward ? range.location : NSMaxRange(range)
            var at = from
            if event.keyCode == 123 { at = from > 0 ? ns.rangeOfComposedCharacterSequence(at:from-1).location : 0 }
            else if event.keyCode == 124 { at = from < ns.length ? NSMaxRange(ns.rangeOfComposedCharacterSequence(at:from)) : ns.length }
            else {
                let row = document.lines.line(at:from),target = row+(event.keyCode == 126 ? -1 : 1)
                if target >= 0 && target < document.lines.starts.count {
                    let start = document.lines.starts[target],end = target+1 < document.lines.starts.count ? document.lines.starts[target+1]-1 : ns.length
                    at = min(end,start+from-document.lines.starts[row]); if at < ns.length { at = ns.rangeOfComposedCharacterSequence(at:at).location }
                }
            }
            if event.modifierFlags.contains(.shift) {
                let anchor = backward ? NSMaxRange(range) : range.location
                return NSRange(location:min(anchor,at),length:abs(anchor-at))
            }
            return NSRange(location:at,length:0)
        }
        applySelections(ranges); statusChanged?(); return true
    }
    override func mouseDown(with event: NSEvent) {
        codeDismiss?()
        hoverWork?.cancel(); hoverOffset = nil
        if event.modifierFlags.intersection([.command,.option,.shift]) == .command {
            codeAction?("definition",characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))); return
        }
        if vimEnabled { document?.vim.cancelPendingCommand() }
        if event.modifierFlags.intersection([.command,.option,.shift]) == [.option,.shift] {
            let anchor = characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
            window?.makeFirstResponder(self)
            var next: NSEvent? = event
            while let current = next {
                let head = characterIndexForInsertion(at:convert(current.locationInWindow,from:nil))
                selectColumns(anchor:anchor,head:head)
                if current.type == .leftMouseUp { break }
                next = window?.nextEvent(matching:[.leftMouseDragged,.leftMouseUp])
            }
            return
        }
        visualAnchor = nil; visualHead = nil
        if event.modifierFlags.intersection([.command,.option,.shift]) == .option {
            let point = convert(event.locationInWindow,from:nil),at = characterIndexForInsertion(at:point)
            setSelections(editingSelections+[NSRange(location:at,length:0)]); window?.makeFirstResponder(self); return
        }
        clearExtraSelections(); super.mouseDown(with:event); synchronizeNativeSelection()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let codeTracking { removeTrackingArea(codeTracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); codeTracking = area
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); window?.acceptsMouseMovedEvents = true
    }
    func cancelCodeHover() {
        hoverWork?.cancel(); hoverWork = nil; hoverOffset = -1; hoverGeneration = UUID()
        (codeHoverDismiss ?? codeDismiss)?()
    }
    func updateCodeHover(at point: NSPoint) {
        guard (textStorage?.length ?? 0) <= 2*1024*1024 else { cancelCodeHover(); return }
        let offset = characterIndexForInsertion(at:point),word = Self.codeWord(in:string,at:offset,maximumLength:512)
        guard word.length > 0,let manager = layoutManager,let container = textContainer else { cancelCodeHover(); return }
        let glyphs = manager.glyphRange(forCharacterRange:word,actualCharacterRange:nil)
        let bounds = manager.boundingRect(forGlyphRange:glyphs,in:container).offsetBy(dx:textContainerOrigin.x,dy:textContainerOrigin.y)
        guard bounds.contains(point) else { cancelCodeHover(); return }
        hoverAnchor = point
        guard hoverOffset != word.location else { return }
        cancelCodeHover(); hoverOffset = word.location
        let generation = hoverGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self,self.hoverGeneration == generation,self.hoverOffset == word.location else { return }
            self.codeAction?("hover",word.location)
        }
        hoverWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.65,execute:work)
    }
    override func mouseMoved(with event: NSEvent) { updateCodeHover(at:convert(event.locationInWindow,from:nil)) }
    override func mouseExited(with event: NSEvent) { cancelCodeHover() }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for:event) ?? NSMenu()
        menu.addItem(.separator())
        for (title,selector) in [("Go to Definition",#selector(codeDefinition)),("Find All References",#selector(codeReferences)),("Rename Symbol…",#selector(codeRename))] {
            let item = NSMenuItem(title:L.text(title),action:selector,keyEquivalent:""); item.target = self; menu.addItem(item)
        }
        let review = NSMenuItem(title:L.text("Add Review Comment…"),action:#selector(addReviewComment),keyEquivalent:""); review.target = self; menu.addItem(review)
        return menu
    }
    @objc func addReviewComment() { reviewAction?() }
    @objc private func codeDefinition() { codeAction?("definition",nil) }
    @objc private func codeReferences() { codeAction?("references",nil) }
    @objc private func codeRename() { codeAction?("rename",nil) }
    override func selectAll(_ sender: Any?) { clearExtraSelections(); super.selectAll(sender) }
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in:rect)
        if Theme.builtInProfile == .crystal, selectedRange().length == 0,
           let manager = layoutManager, let container = textContainer {
            let caret = selectedRange().location, length = (string as NSString).length
            let origin = textContainerOrigin
            let visible = rect.offsetBy(dx:-origin.x,dy:-origin.y)
            let glyphs = manager.glyphRange(forBoundingRect:visible,in:container)
            let characters = manager.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
            var line = NSRect.zero
            if caret == length, manager.extraLineFragmentTextContainer === container {
                line = manager.extraLineFragmentRect
            } else if length > 0, caret <= length, NSLocationInRange(min(caret,length-1),characters) {
                let glyph = manager.glyphIndexForCharacter(at:min(caret,length-1))
                line = manager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
            }
            if !line.isEmpty {
                Theme.selection.withAlphaComponent(0.48).setFill()
                NSRect(x:bounds.minX,y:origin.y+line.minY,width:bounds.width,height:line.height).intersection(rect).fill()
            }
        }
        finder?.drawMatches(rect,in:self)
        guard PreferencesSync.value("indentGuides") == "true",let document,
              let manager = layoutManager,let container = textContainer else { return }
        let origin = textContainerOrigin
        let visible = rect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs = manager.glyphRange(forBoundingRect:visible,in:container)
        let text = string as NSString
        let tab = indentation.width
        let advance = (" " as NSString).size(withAttributes:[.font:Theme.editorFont]).width
        let selection = selectedRange().location
        let selectedStart = document.lines.starts[document.lines.line(at:selection)]
        var cursor = selectedStart,depth = 0
        while cursor < text.length,depth < 256 {
            let c = text.character(at:cursor)
            if c == 9 { depth += tab-depth%tab } else if c == 32 { depth += 1 } else { break }
            cursor += 1
        }
        manager.enumerateLineFragments(forGlyphRange:glyphs) { fragment,_,_,range,_ in
            guard range.length > 0 else { return }
            let offset = manager.characterIndexForGlyph(at:range.location)
            guard document.lines.starts[document.lines.line(at:offset)] == offset else { return }
            var position = offset, column = 0
            while position < text.length,column < 256 {
                let unit = text.character(at:position)
                if unit == 32 { column += 1 }
                else if unit == 9 { column += tab-column%tab }
                else { break }
                position += 1
            }
            guard column >= tab,position < text.length,text.character(at:position) != 10 else { return }
            let start = origin.x+container.lineFragmentPadding
            for indentation in stride(from:0,to:column,by:tab) {
                let active = indentation+tab == depth
                (active ? Theme.accent.withAlphaComponent(0.65) : Theme.secondary.withAlphaComponent(0.22)).setFill()
                NSRect(x:start+CGFloat(indentation)*advance,y:origin.y+fragment.minY,width:0.75,height:fragment.height).fill()
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawDetails(dirtyRect)
        if let rect = normalCaretRect {
            NSGraphicsContext.saveGraphicsState(); bounds.clip()
            Theme.accent.withAlphaComponent(0.55).setFill(); rect.intersection(visibleRect).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let extraSelections,let manager = layoutManager,let container = textContainer else { return }
        NSGraphicsContext.saveGraphicsState(); bounds.clip(); defer { NSGraphicsContext.restoreGraphicsState() }
        for range in extraSelections.dropFirst() {
            if range.length == 0,let window {
                let screen = firstRect(forCharacterRange:range,actualRange:nil)
                let rect = convert(window.convertFromScreen(screen),from:nil)
                Theme.accent.setFill(); NSRect(x:rect.minX,y:rect.minY,width:2,height:rect.height).intersection(visibleRect).fill()
            } else {
                let glyphs = manager.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
                Theme.selection.withAlphaComponent(0.5).setFill()
                manager.enumerateEnclosingRects(forGlyphRange:glyphs,withinSelectedGlyphRange:glyphs,in:container) { rect,_ in
                    rect.offsetBy(dx:self.textContainerOrigin.x,dy:self.textContainerOrigin.y).intersection(self.visibleRect).fill()
                }
            }
        }
    }
    override func paste(_ sender: Any?) {
        guard editingSelections.count > 1,!hasMarkedText() else { super.paste(sender); return }
        if let value = NSPasteboard.general.string(forType:.string) {
            let lines = value.components(separatedBy:"\n")
            if lines.count == editingSelections.count { performMultiEdit(editingSelections,replacements:lines) }
            else { performMultiEdit(editingSelections,replacement:value) }
        }
    }
    override func copy(_ sender: Any?) {
        guard editingSelections.count > 1 else { super.copy(sender); return }
        let ns = string as NSString,value = editingSelections.map { ns.substring(with:$0) }.joined(separator:"\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value,forType:.string)
    }
    override func cut(_ sender: Any?) {
        guard editingSelections.count > 1,!hasMarkedText() else { super.cut(sender); return }
        copy(sender); performMultiEdit(editingSelections,replacement:"")
    }
    override func shouldChangeText(in affectedCharRange: NSRange,replacementString: String?) -> Bool {
        let allowed = super.shouldChangeText(in:affectedCharRange,replacementString:replacementString)
        if allowed,var snippet = pluginSnippet { pluginSnippet = snippet.edit(affectedCharRange,replacementLength:(replacementString ?? "").utf16.count) ? snippet : nil }
        return allowed
    }
    override func insertText(_ insertString: Any,replacementRange: NSRange) {
        let value = (insertString as? NSAttributedString)?.string ?? (insertString as? String) ?? ""
        if value.count == 1,"}])".contains(value),editingSelections.count == 1,!hasMarkedText() {
            let selection = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
            let start = document?.lines.starts[document!.lines.line(at:selection.location)] ?? 0
            let prefix = (string as NSString).substring(with:NSRange(location:start,length:selection.location-start))
            let unit = indentation.unit
            if selection.length == 0,prefix.hasSuffix(unit),prefix.allSatisfy({ $0 == " " || $0 == "\t" }) {
                super.insertText(String(prefix.dropLast(unit.count))+value,replacementRange:NSRange(location:start,length:selection.location-start)); return
            }
        }
        if vimEnabled,document?.vim.mode == .replace,editingSelections.count == 1,!hasMarkedText() {
            let ns = string as NSString,start = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
            var end = NSMaxRange(start)
            if start.length == 0 {
                for character in value {
                    if character == "\n" { break }
                    if end < ns.length,ns.substring(with:ns.rangeOfComposedCharacterSequence(at:end)) != "\n" { end = NSMaxRange(ns.rangeOfComposedCharacterSequence(at:end)) }
                }
            }
            let range = NSRange(location:start.location,length:end-start.location)
            replacedCharacters.append((start.location,ns.substring(with:range),value.utf16.count))
            super.insertText(value,replacementRange:range); return
        }
        guard editingSelections.count > 1,!hasMarkedText() else { super.insertText(insertString,replacementRange:replacementRange); return }
        performMultiEdit(editingSelections,replacement:value)
    }
    override func deleteBackward(_ sender: Any?) {
        if vimEnabled,document?.vim.mode == .replace,!hasMarkedText(),selectedRange().length == 0,
           let last = replacedCharacters.last,selectedRange().location == last.0+last.2 {
            replacedCharacters.removeLast()
            super.insertText(last.1,replacementRange:NSRange(location:last.0,length:last.2))
            setSelectedRange(NSRange(location:last.0,length:0)); return
        }
        guard editingSelections.count > 1,!hasMarkedText() else { super.deleteBackward(sender); return }
        let ns = string as NSString
        performMultiEdit(editingSelections.map { r in r.length > 0 || r.location == 0 ? r : ns.rangeOfComposedCharacterSequence(at:r.location-1) },replacement:"")
    }
    override func deleteForward(_ sender: Any?) {
        guard editingSelections.count > 1,!hasMarkedText() else { super.deleteForward(sender); return }
        let ns = string as NSString
        performMultiEdit(editingSelections.map { r in r.length > 0 || r.location == ns.length ? r : ns.rangeOfComposedCharacterSequence(at:r.location) },replacement:"")
    }
    override func insertNewline(_ sender: Any?) { insertIndentedNewline(sender) }

    func performMultiEdit(_ ranges: [NSRange],replacement: String) {
        do {
            let result = try MultiEdit.apply(ranges,replacement:replacement,to:string)
            restoreMultiEdit(result.text,selections:result.selections.map(NSValue.init(range:)))
        } catch { NSSound.beep() }
    }
    func performMultiEdit(_ ranges: [NSRange],replacements: [String]) {
        do {
            let result = try MultiEdit.apply(ranges,replacements:replacements,to:string)
            restoreMultiEdit(result.text,selections:result.selections.map(NSValue.init(range:)))
        } catch { NSSound.beep() }
    }
    func restoreMultiEdit(_ text: String,selections: [NSValue]) {
        pluginSnippet = nil; pluginSnippetOwner = nil
        let before = string,previous = editingSelections.map(NSValue.init(range:))
        let manager = undoManager
        manager?.beginUndoGrouping(); manager?.disableUndoRegistration()
        textStorage?.replaceCharacters(in:NSRange(location:0,length:(string as NSString).length),with:text)
        didChangeText(); applySelections(selections.map(\.rangeValue))
        manager?.enableUndoRegistration()
        manager?.registerUndo(withTarget:self) { $0.restoreMultiEdit(before,selections:previous) }
        manager?.setActionName("Multi-cursor Edit"); manager?.endUndoGrouping()
    }
    override func insertTab(_ sender: Any?) {
        if editingSelections.count > 1,!hasMarkedText() {
            performMultiEdit(editingSelections,replacement:indentation.unit); return
        }
        if selectedRange().length > 0,!hasMarkedText() { indentLines(sender); return }
        if !indentation.usesTabs {
            let width = indentation.width
            let offset = selectedRange().location,start = document.map { $0.lines.starts[$0.lines.line(at:offset)] } ?? 0
            let column = (string as NSString).substring(with:NSRange(location:start,length:offset-start)).count
            insertText(String(repeating:" ",count:width-column%width),replacementRange:selectedRange())
        } else { super.insertTab(sender) }
    }
    override func insertBacktab(_ sender: Any?) { if hasMarkedText() { super.insertBacktab(sender) } else { outdentLines(sender) } }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { pluginSnippet = nil }
        if let snippet = pluginSnippet { let range = selectedRange(); if range.location < snippet.current.location || NSMaxRange(range) > NSMaxRange(snippet.current) { pluginSnippet = nil } }
        if event.keyCode == 48,var snippet = pluginSnippet,!hasMarkedText() {
            if let range = snippet.advance(backwards:event.modifierFlags.contains(.shift)) { setSelectedRange(range); pluginSnippet = snippet.isFinal ? nil : snippet }
            else { pluginSnippet = nil }
            return
        }
        cancelCodeHover()
        if event.modifierFlags.intersection([.command,.control,.option,.shift]) == .option,[123,124].contains(event.keyCode),!hasMarkedText() { codeAction?(event.keyCode == 123 ? "back" : "forward",nil); return }
        if completionKey?(event) == true { return }
        if event.modifierFlags.intersection([.command,.control,.option,.shift]) == .control,event.keyCode == 49 { codeAction?("completion",nil); return }
        if handleColumnKey(event) { return }
        if vimEnabled,handleVisualKey(event) { return }
        if event.keyCode == 53,editingSelections.count > 1 {
            multiPending = ""; multiCount = ""; multiOperatorCount = 1
            if document?.vim.mode == .insert { document?.vim.escape(); statusChanged?(); needsDisplay = true; return }
            let first = editingSelections[0]; clearExtraSelections(); setSelectedRange(first); document?.vim.escape(); statusChanged?(); return
        }
        if !hasMarkedText(),moveMultipleCarets(event) { return }
        guard vimEnabled, let document, !hasMarkedText() else { super.keyDown(with:event); return }
        let vim = document.vim
        if event.keyCode == 53 {
            vim.sync(text:string,cursor:selectedRange().location); vim.key("Escape"); setSelectedRange(NSRange(location:vim.cursor,length:0)); statusChanged?(); needsDisplay = true; return
        }
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) { super.keyDown(with:event); return }
        guard vim.mode == .normal else { super.keyDown(with:event); return }
        let key = event.characters ?? ""
        if editingSelections.count > 1 {
            handleMultiVim(key:event.modifierFlags.contains(.control) && event.charactersIgnoringModifiers == "r" ? "Ctrl+r" : key); return
        }
        if [":","/","?"].contains(key) { exCommand?(key); return }
        vim.sync(text:string,cursor:selectedRange().location)
        let clipboardRegister = ["+","*"].contains(vim.activeRegister),registerRevision = vim.registerRevision
        if clipboardRegister,["p","P"].contains(key),let value = NSPasteboard.general.string(forType:.string) { vim.setRegister(vim.activeRegister,value:value) }
        vim.key(event.modifierFlags.contains(.control) && event.charactersIgnoringModifiers == "r" ? "Ctrl+r" : key)
        if clipboardRegister,vim.registerRevision != registerRevision {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(vim.register,forType:.string)
        }
        if vim.mode == .replace,key == "R" { replacedCharacters.removeAll() }
        let resultCursor = vim.cursor
        if vim.changed, shouldChangeText(in:NSRange(location:0,length:(string as NSString).length), replacementString:vim.text) {
            applyingVim = true
            textStorage?.replaceCharacters(in:NSRange(location:0,length:(string as NSString).length),with:vim.text)
            didChangeText()
            applyingVim = false
        }
        setSelectedRange(NSRange(location:min(resultCursor,(string as NSString).length),length:0))
        scrollRangeToVisible(selectedRange()); statusChanged?(); needsDisplay = true
    }
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        // Draw the Normal-mode block in draw(_:), where selection invalidation clears it fully.
        guard !(vimEnabled && document?.vim.mode == .normal) else { return }
        super.drawInsertionPoint(in:rect,color:Theme.accent,turnedOn:flag)
    }
    var normalCaretRect: NSRect? {
        guard vimEnabled,document?.vim.mode == .normal,let window,window.firstResponder === self,
              selectedRange().length == 0 else { return nil }
        let rect = convert(window.convertFromScreen(firstRect(forCharacterRange:selectedRange(),actualRange:nil)),from:nil)
        return NSRect(x:rect.minX,y:rect.minY,width:max(8,Theme.fontSize*0.6),height:rect.height)
    }
}

final class EditorPane: NSView, NSTextViewDelegate {
    let textView: EditorTextView
    let scroll = ResponsiveScrollView()
    let gutter = LineNumbers()
    let document: OpenDocument
    var onChange: (() -> Void)?
    var onTextChanged: (() -> Void)?
    var onFocus: (() -> Void)?
    var onScroll: ((DocumentScrollAnchor) -> Void)?
    var onHintViewportChanged: (() -> Void)?
    private var hintUpdate: DispatchWorkItem?
    private var lastHintRow = 0
    private var followingPreviewScroll = false
    let finder = EditorFind()
    let scopeList = NSPopUpButton()
    var formatMarks = IndexSet()
    let feedback = NSTextField(labelWithString:"")
    var feedbackTimer: DispatchWorkItem?
    let minimap = EditorMinimap()
    let sticky = NSButton()
    let backdrop = EditorBackdrop()
    private var highlighting = false
    private var highlightWork: DispatchWorkItem?
    var paintedSyntaxRange: NSRange?

    init(document: OpenDocument, vim: Bool) {
        self.document = document
        let manager = FoldingLayoutManager(), container = NSTextContainer(size:NSSize(width:0,height:CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true; manager.allowsNonContiguousLayout = true; manager.addTextContainer(container); document.storage.addLayoutManager(manager)
        textView = EditorTextView(frame:NSRect(x:0,y:0,width:800,height:600),textContainer:container)
        super.init(frame:.zero)
        wantsLayer = true; clipsToBounds = true; layer?.masksToBounds = true
        textView.clipsToBounds = true; scroll.clipsToBounds = true
        scroll.contentView.clipsToBounds = true
        textView.document = document; textView.vimEnabled = vim
        gutter.pane = self; gutter.bookmarks = EditorBookmark.marks(for:document)
        minimap.pane = self
        minimap.setAccessibilityLabel(L.text("Code minimap"))
        NotificationCenter.default.addObserver(self,selector:#selector(sourceAnalysisChanged(_:)),name:EditorSyntaxState.changed,object:document)
        textView.registerForDraggedTypes(textView.registeredDraggedTypes+[.fileURL])
        textView.delegate = self; textView.isRichText = false; textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false; textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false; textView.isContinuousSpellCheckingEnabled = false
        textView.font = Theme.editorFont
        textView.textColor = Theme.foreground; textView.drawsBackground = false
        textView.insertionPointColor = Theme.accent
        textView.selectedTextAttributes = [.backgroundColor:Theme.selection]
        textView.textContainerInset = NSSize(width:8,height:12)
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width:0,height:0); textView.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        textView.usesFindBar = true; textView.isIncrementalSearchingEnabled = true
        textView.setAccessibilityLabel("Source editor")
        scroll.documentView = textView; scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.borderType = .noBorder
        gutter.editor = textView
        gutter.updateWidth()
        minimap.widthAnchor.constraint(equalToConstant:68).isActive = true
        let row = Theme.stack([gutter,scroll,minimap],spacing:0)
        gutter.heightAnchor.constraint(equalTo:row.heightAnchor).isActive = true
        scroll.heightAnchor.constraint(equalTo:row.heightAnchor).isActive = true
        scroll.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        minimap.heightAnchor.constraint(equalTo:row.heightAnchor).isActive = true
        Theme.pin(backdrop,in:self); backdrop.refresh()
        Theme.pin(row,in:self)
        sticky.isBordered = false; sticky.wantsLayer = true; sticky.alignment = .left
        sticky.target = self; sticky.action = #selector(jumpSticky); sticky.isHidden = true
        sticky.translatesAutoresizingMaskIntoConstraints = false; addSubview(sticky)
        NSLayoutConstraint.activate([sticky.topAnchor.constraint(equalTo:scroll.topAnchor),
            sticky.leadingAnchor.constraint(equalTo:scroll.leadingAnchor),sticky.trailingAnchor.constraint(equalTo:scroll.trailingAnchor),
            sticky.heightAnchor.constraint(equalToConstant:26)])
        scopeList.isHidden = true; scopeList.target = self; scopeList.action = #selector(chooseScope)
        scopeList.controlSize = .small; scopeList.lineBreakMode = .byTruncatingTail
        feedback.isHidden = true; feedback.drawsBackground = true
        finder.pane = self; textView.finder = finder
        NotificationCenter.default.addObserver(self,selector:#selector(storageEdited),name:NSTextStorage.didProcessEditingNotification,object:document.storage)
        for view in [scopeList,feedback,finder] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            finder.trailingAnchor.constraint(equalTo:scroll.trailingAnchor,constant:-12),
            finder.topAnchor.constraint(equalTo:scroll.topAnchor,constant:8),
            scopeList.trailingAnchor.constraint(equalTo:scroll.trailingAnchor,constant:-12),
            scopeList.bottomAnchor.constraint(equalTo:scroll.bottomAnchor,constant:-15),
            scopeList.widthAnchor.constraint(equalToConstant:235),
            feedback.centerXAnchor.constraint(equalTo:scroll.centerXAnchor),
            feedback.bottomAnchor.constraint(equalTo:scroll.bottomAnchor,constant:-46)])
        textView.statusChanged = { [weak self] in self?.onChange?() }
        NotificationCenter.default.addObserver(self, selector:#selector(scrolled),name:NSView.boundsDidChangeNotification,object:scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
        highlight()
        updatePreferences(); minimap.refreshGit()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func scrolled() {
        textView.cancelCodeHover(); refreshSticky()
        gutter.needsDisplay = true; minimap.needsDisplay = true; paintSyntax()
        if !followingPreviewScroll { onScroll?(scrollAnchor) }
        guard onHintViewportChanged != nil,PreferencesSync.value("inlineHints") == "true" else { return }
        hintUpdate?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let row = Int(self.scrollAnchor.line)
            if abs(row-self.lastHintRow) >= 60 { self.lastHintRow = row; self.onHintViewportChanged?() }
        }
        hintUpdate = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3,execute:work)
    }
    var scrollAnchor: DocumentScrollAnchor {
        guard let manager = textView.layoutManager,let container = textView.textContainer,document.storage.length > 0 else { return DocumentScrollAnchor(line:1,progress:0) }
        let y = scroll.contentView.bounds.minY,origin = textView.textContainerOrigin
        let offset = manager.characterIndex(for:NSPoint(x:0,y:max(0,y-origin.y)),in:container,fractionOfDistanceBetweenInsertionPoints:nil)
        let row = document.lines.line(at:min(offset,document.storage.length-1))
        let start = document.lines.starts[row],end = row+1 < document.lines.starts.count ? document.lines.starts[row+1] : document.storage.length
        let rect = manager.boundingRect(forGlyphRange:manager.glyphRange(forCharacterRange:NSRange(location:start,length:end-start),actualCharacterRange:nil),in:container)
        let fraction = max(0,min(0.999,(y-origin.y-rect.minY)/max(1,rect.height)))
        let maximum = max(0,textView.frame.height-scroll.contentView.bounds.height)
        return DocumentScrollAnchor(line:Double(row+1)+Double(fraction),progress:maximum > 0 ? Double(max(0,min(1,y/maximum))) : 0)
    }
    var lastVisibleSourceLine: Int {
        guard let manager = textView.layoutManager, let container = textView.textContainer,
              document.storage.length > 0 else { return 0 }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs = manager.glyphRange(forBoundingRect:visible,in:container)
        guard glyphs.length > 0 else { return 0 }
        let glyph = NSMaxRange(glyphs)-1
        return document.lines.line(at:manager.characterIndexForGlyph(at:glyph))
    }
    func scrollFromPreview(_ anchor: DocumentScrollAnchor) {
        guard let manager = textView.layoutManager,let container = textView.textContainer else { return }
        let row = min(document.lines.starts.count-1,max(0,Int(anchor.line)-1))
        let start = document.lines.starts[row],end = row+1 < document.lines.starts.count ? document.lines.starts[row+1] : document.buffer.text.utf16.count
        let range = NSRange(location:start,length:end-start)
        manager.ensureLayout(forCharacterRange:range)
        let rect = manager.boundingRect(forGlyphRange:manager.glyphRange(forCharacterRange:range,actualCharacterRange:nil),in:container)
        let maximum = max(0,textView.frame.height-scroll.contentView.bounds.height)
        let target = anchor.progress <= 0.001 ? 0 : anchor.progress >= 0.999 ? maximum : textView.textContainerOrigin.y+rect.minY+CGFloat(anchor.line-floor(anchor.line))*rect.height
        followingPreviewScroll = true
        scroll.contentView.scroll(to:NSPoint(x:scroll.contentView.bounds.minX,y:max(0,min(maximum,target))))
        scroll.reflectScrolledClipView(scroll.contentView)
        DispatchQueue.main.async { [weak self] in self?.followingPreviewScroll = false }
    }
    func textView(_ textView: NSTextView,shouldChangeTextIn affectedCharRange: NSRange,replacementString: String?) -> Bool {
        for manager in document.storage.layoutManagers.compactMap({ $0 as? FoldingLayoutManager }) where !manager.hidden.isEmpty { manager.hidden = [] }
        if self.textView.vimEnabled,!self.textView.applyingVim,(document.vim.mode == .insert || document.vim.mode == .replace),let replacementString {
            document.vim.recordNativeEdit(range:affectedCharRange,replacement:replacementString,cursor:textView.selectedRange().location)
        }
        return true
    }
    @objc private func storageEdited() {
        guard document.storage.editedMask.contains(.editedCharacters) else { return }
        finder.refresh(jump:false); formatMarks.removeAll(); feedback.isHidden = true
    }
    func textDidChange(_ notification: Notification) {
        gutter.updateWidth()
        guard !highlighting else { return }
        let before = document.buffer.text
        if !textView.applyingVim { document.vim.recordInsertion(before:before,cursor:textView.selectedRange().location); document.vim.sync(text:document.storage.string,cursor:textView.selectedRange().location) }
        document.buffer.update(document.storage.string)
        document.syntax.request(document)
        onTextChanged?()
        gutter.needsDisplay = true; minimap.invalidateCodeMap(); onChange?()
        highlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.highlight() }
        highlightWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:work)
    }
    func textViewDidChangeSelection(_ notification: Notification) { trackScope(); revealSelection(); textView.needsDisplay = true; textView.synchronizeNativeSelection(); highlightBrackets(); gutter.needsDisplay = true; onFocus?(); onChange?() }
    func textDidBeginEditing(_ notification: Notification) { onFocus?() }
    func updateFont() {
        textView.font = Theme.editorFont
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = ceil(Theme.fontSize*1.45)
        paragraph.defaultTabInterval = Theme.editorFont.maximumAdvancement.width*CGFloat(textView.indentation.width)
        paragraph.tabStops = []; textView.defaultParagraphStyle = paragraph
        document.storage.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:document.storage.length))
        textView.typingAttributes[.paragraphStyle] = paragraph; gutter.needsDisplay = true
    }
    func updatePreferences() {
        backdrop.refresh(); refreshSticky(); textView.needsDisplay = true
        minimap.isHidden = PreferencesSync.value("showMinimap") != "true"
        updateFont(); setLineNumbersVisible(PreferencesSync.value("lineNumbers") == "true")
        let wrap = PreferencesSync.value("wordWrap") == "true"
        textView.isHorizontallyResizable = !wrap; scroll.hasHorizontalScroller = !wrap
        textView.textContainer?.widthTracksTextView = wrap
        textView.textContainer?.containerSize = NSSize(width:wrap ? max(100,scroll.contentSize.width) : CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        if wrap { textView.setFrameSize(NSSize(width:scroll.contentSize.width,height:textView.frame.height)) }
    }
    func setLineNumbersVisible(_ visible: Bool) {
        gutter.isHidden = !visible
        needsLayout = true
    }
    override func layout() {
        super.layout()
        if PreferencesSync.value("wordWrap") == "true" {
            textView.textContainer?.containerSize = NSSize(width:max(100,scroll.contentSize.width),height:CGFloat.greatestFiniteMagnitude)
            textView.setFrameSize(NSSize(width:scroll.contentSize.width,height:textView.frame.height))
        }
    }
    func updateTheme() {
        textView.textColor = Theme.foreground; textView.insertionPointColor = Theme.accent
        textView.selectedTextAttributes = [.backgroundColor:Theme.selection]
        gutter.needsDisplay = true; minimap.invalidateCodeMap(); highlight()
    }
    func refreshCodePresentation() {
        gutter.updateWidth()
        gutter.needsDisplay = true
        minimap.invalidateCodeMap()
        highlight()
        applyCodeDiagnostics()
        onChange?()
    }
    func applyCodeDiagnostics() {
        minimap.needsDisplay = true
        let whole = NSRange(location:0,length:(document.storage.string as NSString).length)
        textView.layoutManager?.removeTemporaryAttribute(.underlineStyle,forCharacterRange:whole)
        for diagnostic in document.codeDiagnostics.prefix(500) {
            guard let range = try? diagnostic.range.range(in:document.buffer.text,index:document.lines),NSMaxRange(range) <= whole.length else { continue }
            textView.layoutManager?.addTemporaryAttributes([.underlineStyle:NSUnderlineStyle.single.rawValue,.underlineColor:(diagnostic.severity == 1 ? NSColor.systemRed : NSColor.systemOrange)],forCharacterRange:range)
        }
    }
    private func highlight() {
        document.syntax.request(document); paintSyntax(reset:true); highlightBrackets()
    }

}

final class LineNumbers: NSView {
    weak var editor: NSTextView?
    weak var pane: EditorPane?
    private lazy var width = widthAnchor.constraint(equalToConstant:46)
    var bookmarks = Set<Int>()
    var foldHits: [(CGRect,Int)] = []
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame:frame)
        clipsToBounds = true
        width.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateWidth() {
        let digits = String(pane?.document.lines.starts.count ?? 1).count
        let desired = max(46,CGFloat(digits)*8+24)
        if width.constant != desired { width.constant = desired }
    }
    func numberLabel(row: Int,current: Int) -> String {
        String(PreferencesSync.value("relativeLineNumbers") == "true" && row != current ? abs(row-current) : row+1)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        if let hit = foldHits.first(where:{ $0.0.contains(point) }) { pane?.toggleFold(line:hit.1) }
        else { super.mouseDown(with:event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        foldHits.removeAll()
        guard let editor,let pane,let lm = editor.layoutManager,let tc = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let viewport = editor.visibleRect
        // Horizontal scrolling must not change which source lines get numbers.
        let verticalViewport = NSRect(x:0,y:viewport.minY-origin.y,width:viewport.width,height:viewport.height)
        let glyphs = lm.glyphRange(forBoundingRect:verticalViewport,in:tc)
        let current = pane.document.lines.line(at:editor.selectedRange().location)
        let starts = pane.document.lines.starts
        var glyph = glyphs.location

        func drawNumber(row: Int,fragment: NSRect) {
            let point = convert(NSPoint(x:0,y:fragment.minY+origin.y),from:editor)
            let y = point.y+max(0,(fragment.height-15)/2)
            guard y+18 > bounds.minY,y < bounds.maxY else { return }
            if pane.formatMarks.contains(row) {
                NSColor.systemBlue.setFill(); NSRect(x:bounds.maxX-3,y:point.y,width:2,height:fragment.height).fill()
            }
            if let fold = pane.document.syntax.analysis.fold(atLine:row) {
                foldHits.append((CGRect(x:0,y:y,width:15,height:18),row))
                let mark = (pane.folding.hides(fold.range.location) ? "▸" : "▾") as NSString
                mark.draw(at:NSPoint(x:2,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:Theme.accent])
            }
            if bookmarks.contains(row) {
                Theme.accent.setFill(); NSBezierPath(ovalIn:NSRect(x:bounds.maxX-7,y:y+4,width:6,height:6)).fill()
            }
            let label = numberLabel(row:row,current:current) as NSString
            let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:row == current ? .medium : .regular),.foregroundColor:row == current ? Theme.foreground : Theme.secondary]
            label.draw(at:NSPoint(x:bounds.maxX-10-label.size(withAttributes:attrs).width,y:y),withAttributes:attrs)
        }
        while glyph < NSMaxRange(glyphs) {
            var range = NSRange()
            let fragment = lm.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&range)
            let index = lm.characterIndexForGlyph(at:glyph)
            let row = pane.document.lines.line(at:index)
            if starts[row] == index,!pane.folding.hides(index) { drawNumber(row:row,fragment:fragment) }
            glyph = max(glyph+1,NSMaxRange(range))
        }
        let length = pane.document.storage.length
        if starts.last == length,
           NSMaxRange(lm.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)) == length,
           lm.extraLineFragmentTextContainer === tc {
            drawNumber(row:starts.count-1,fragment:lm.extraLineFragmentRect)
        }
    }
}

final class HierarchyOutlineView: ResponsiveOutlineView {
    override func drawBackground(inClipRect clipRect: NSRect) {
        NSGraphicsContext.saveGraphicsState(); bounds.clip(); defer { NSGraphicsContext.restoreGraphicsState() }
        super.drawBackground(inClipRect:clipRect)
        Theme.secondary.withAlphaComponent(0.18).setStroke()
        let visible = rows(in:clipRect)
        guard visible.location != NSNotFound else { return }
        for row in visible.location..<NSMaxRange(visible) {
            guard let item = item(atRow:row) else { continue }
            let depth = level(forItem:item), rect = rect(ofRow:row)
            for level in 0..<max(0,depth) {
                let x = CGFloat(level)*indentationPerLevel+9
                let path = NSBezierPath(); path.move(to:NSPoint(x:x,y:rect.minY)); path.line(to:NSPoint(x:x,y:rect.maxY)); path.lineWidth = 1; path.stroke()
            }
        }
    }
}
