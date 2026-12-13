import AppKit

final class EditorFind: NSView, NSSearchFieldDelegate {
    weak var pane: EditorPane?
    let field = NSSearchField()
    let count = NSTextField(labelWithString:"")
    private(set) var matches = [NSRange]()
    private(set) var current = 0
    private var pending: LanguageQueryTicket?
    override init(frame: NSRect) {
        super.init(frame:frame)
        isHidden = true; wantsLayer = true; layer?.cornerRadius = 9
        field.delegate = self; field.placeholderString = L.text("Find")
        field.widthAnchor.constraint(equalToConstant:152).isActive = true
        count.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        let buttons = ["chevron.up","chevron.down","xmark"].enumerated().map { i,name in
            let b = NSButton(image:NSImage(systemSymbolName:name,accessibilityDescription:nil)!,target:self,action:#selector(clicked(_:)))
            b.tag = i; b.isBordered = false; b.toolTip = L.text(["Previous Match","Next Match","Close"][i])
            return b
        }
        Theme.pin(Theme.stack([field,count]+buttons,spacing:6),in:self,inset:6)
    }
    required init?(coder:NSCoder) { fatalError() }
    func show() {
        guard let pane else { return }
        pane.scroll.isFindBarVisible = false
        layer?.backgroundColor = Theme.panel.cgColor
        let selected = pane.textView.selectedRange()
        if selected.length > 0,selected.length < 256 {
            field.stringValue = pane.document.storage.attributedSubstring(from:selected).string
        } else if field.stringValue.isEmpty { field.stringValue = NSPasteboard(name:.find).string(forType:.string) ?? "" }
        isHidden = false; field.selectText(nil); refresh()
    }
    func close() {
        pending?.cancel(); isHidden = true; matches = []
        pane?.textView.needsDisplay = true; window?.makeFirstResponder(pane?.textView)
    }
    @objc private func clicked(_ sender:NSButton) {
        if sender.tag == 2 { close() } else { move(sender.tag == 0 ? -1 : 1) }
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy action:Selector) -> Bool {
        if action == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        if action == #selector(NSResponder.insertNewline(_:)) {
            move(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1); return true
        }
        return false
    }
    func controlTextDidChange(_ obj:Notification) { refresh() }
    func refresh(jump:Bool = true) {
        guard !isHidden,let pane else { return }
        pending?.cancel(); matches = []; count.stringValue = "0/0"; pane.textView.needsDisplay = true
        let query = field.stringValue
        guard !query.isEmpty else { return }
        if jump {
            let pasteboard = NSPasteboard(name:.find)
            pasteboard.clearContents(); pasteboard.setString(query,forType:.string)
        }
        let text = pane.document.storage.string as NSString,anchor = pane.textView.selectedRange().location
        let work = LanguageQueryTicket()
        let task = DispatchWorkItem { [weak self] in
            var ranges = [NSRange](),start = 0
            while start < text.length && ranges.count < 50000 {
                if work.cancelled == true { return }
                let r = text.range(of:query,options:.caseInsensitive,range:NSRange(location:start,length:text.length-start))
                guard r.location != NSNotFound,r.length > 0 else { break }
                ranges.append(r); start = NSMaxRange(r)
            }
            let result = ranges
            DispatchQueue.main.async { [weak self,weak job = work] in
                guard let self,let job,self.pending === job,!job.cancelled else { return }
                self.matches = result; self.current = result.firstIndex { $0.location >= anchor } ?? 0
                self.pane?.minimap.needsDisplay = true
                if jump { self.move(0) } else { self.updateCount() }
            }
        }
        pending = work
        DispatchQueue.global(qos:.userInitiated).async(execute:task)
    }
    private func updateCount() {
        count.stringValue = matches.isEmpty ? "0/0" : "\(current+1)/\(matches.count)"+(matches.count == 50000 ? "+" : "")
        pane?.textView.needsDisplay = true
    }
    func move(_ step:Int) {
        guard !matches.isEmpty,let view = pane?.textView else { return }
        current = (current+step+matches.count)%matches.count
        updateCount()
        let range = matches[current]
        guard NSMaxRange(range) <= (view.textStorage?.length ?? 0) else { return }
        view.setSelectedRange(NSRange(location:range.location,length:0))
        view.scrollRangeToVisible(range); view.needsDisplay = true
    }
    func drawMatches(_ rect:NSRect,in view:NSTextView) {
        guard !matches.isEmpty,let lm = view.layoutManager,let tc = view.textContainer else { return }
        let origin = view.textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect:rect.offsetBy(dx:-origin.x,dy:-origin.y),in:tc)
        let visible = lm.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
        var low = 0,high = matches.count
        while low < high {
            let mid = (low+high)/2
            if NSMaxRange(matches[mid]) <= visible.location { low = mid+1 } else { high = mid }
        }
        for i in low..<matches.count {
            if matches[i].location >= NSMaxRange(visible) { break }
            guard NSMaxRange(matches[i]) <= (view.textStorage?.length ?? 0) else { break }
            let range = lm.glyphRange(forCharacterRange:matches[i],actualCharacterRange:nil)
            NSColor.systemOrange.withAlphaComponent(i == current ? 0.56 : 0.24).setFill()
            lm.enumerateEnclosingRects(forGlyphRange:range,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),in:tc) { r,_ in
                NSBezierPath(roundedRect:r.offsetBy(dx:origin.x,dy:origin.y),xRadius:3,yRadius:3).fill()
            }
        }
    }
}

extension WorkspaceController {
    @objc func toggleScopeList() {
        guard let pane = activePane else { return }
        pane.scopeList.isHidden.toggle(); pane.trackScope(rebuild:true)
    }
}
extension EditorPane {
    func trackScope(rebuild:Bool = false) {
        guard !scopeList.isHidden else { return }
        let scopes = document.syntax.scopes
        if rebuild {
            scopeList.removeAllItems(); scopeList.addItem(withTitle:L.text("Document Outline"))
            for s in scopes { scopeList.addItem(withTitle:"\(s.row+1)   "+s.title) }
        }
        let row = document.lines.line(at:textView.selectedRange().location)
        let i = scopes.lastIndex { $0.row <= row && $0.end >= row } ?? -1
        scopeList.selectItem(at:i+1)
    }
    @objc func chooseScope() {
        let i = scopeList.indexOfSelectedItem-1
        guard document.syntax.scopes.indices.contains(i) else { return }
        let row = document.syntax.scopes[i].row
        if document.lines.starts.indices.contains(row) { jumpTo(row) }
    }
}
