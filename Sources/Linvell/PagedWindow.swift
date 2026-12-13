import AppKit
import LinvellCore

private final class PageScroll: ResponsiveScrollView {
    var turn: ((Bool,Bool) -> Bool)?
    private var lastTurn: TimeInterval = 0
    override func scrollWheel(with event: NSEvent) {
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        let delta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
        let visible = documentVisibleRect
        let dimension = horizontal ? documentView?.bounds.width : documentView?.bounds.height
        let start = horizontal ? visible.minX : visible.minY
        let end = horizontal ? visible.maxX : visible.maxY
        if delta != 0,event.timestamp-lastTurn > 0.16,let dimension,
           (delta < 0 ? end >= dimension-1 : start <= 1),
           turn?(delta < 0,horizontal) == true {
            lastTurn = event.timestamp; return
        }
        super.scrollWheel(with:event)
    }
}

/// Independent windows keep paged content out of the ordinary full-text recovery and LSP paths.
final class PagedWindow: NSWindowController,NSWindowDelegate,NSTextViewDelegate {
    static var openWindows: [PagedWindow] = []
    static func showFile(_ url: URL,hex: Bool = false) {
        do {
            if let open = openWindows.first(where:{ $0.file.url == url && $0.hex == hex }) {
                open.window?.makeKeyAndOrderFront(nil); return
            }
            let viewer = try PagedWindow(file:PagedFile(url:url),hex:hex)
            openWindows.append(viewer); viewer.showWindow(nil)
        } catch { NSApp.presentError(error) }
    }
    private var file: PagedFile
    private var hex: Bool
    private let editor = NSTextView()
    private let info = Theme.label("",size:12,color:Theme.secondary)
    private let jump = NSTextField()
    private let slider = NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private var shown = 0..<0
    private var pageChanged = false
    private let scroll = PageScroll()
    private var pageSize = 65536
    private var previousOffsets = [Int]()
    private var busy = false
    init(file: PagedFile,hex: Bool) throws {
        self.file = file; self.hex = hex
        let win = NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:700),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        super.init(window:win)
        win.delegate = self; win.isReleasedWhenClosed = false; win.center()
        win.title = file.url.lastPathComponent; win.minSize = NSSize(width:680,height:360)
        scroll.turn = { [weak self] forward,horizontal in
            guard let self,!self.busy,horizontal == (self.pageSize == 4096 && !self.hex) else { return false }
            if forward {
                guard self.shown.upperBound < self.file.size else { return false }
                self.next()
            } else {
                guard self.shown.lowerBound > 0 else { return false }
                self.previous()
                if horizontal { self.editor.scrollToEndOfDocument(nil); self.editor.scrollRangeToVisible(NSRange(location:self.editor.string.utf16.count,length:0)) }
                else { self.editor.scrollToEndOfDocument(nil) }
            }
            return true
        }
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        editor.isRichText = false; editor.allowsUndo = true; editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false; editor.isAutomaticTextReplacementEnabled = false
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = true
        editor.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = false; editor.textContainer?.containerSize = editor.maxSize
        editor.font = .monospacedSystemFont(ofSize:Theme.fontSize,weight:.regular)
        editor.backgroundColor = Theme.canvas; editor.textColor = Theme.foreground; editor.delegate = self
        scroll.documentView = editor
        slider.target = self; slider.action = #selector(seek); slider.isContinuous = false
        jump.target = self; jump.action = #selector(go); jump.widthAnchor.constraint(equalToConstant:120).isActive = true
        let bar = Theme.stack([Theme.actionButton("Previous Page",target:self,action:#selector(previous)),
            Theme.actionButton("Next Page",target:self,action:#selector(next)),jump,info,NSView(),
            Theme.actionButton("Save",target:self,action:#selector(saveFile))])
        Theme.pin(Theme.stack([bar,slider,scroll],orientation:.vertical,spacing:10),in:win.contentView!,inset:12)
        try display(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    func textDidChange(_ notification: Notification) { pageChanged = true; window?.isDocumentEdited = true }
    private func commit() throws {
        if pageChanged {
            let data = Data(editor.string.utf8)
            try file.replace(shown,with:data)
            shown = shown.lowerBound..<shown.lowerBound+data.count; pageChanged = false
        }
    }
    private func display(_ position: Int) throws {
        let start = min(file.size,max(0,position))
        let page: (Range<Int>,Data)
        if hex {
            let range = start..<min(file.size,start+4096)
            page = (range,try file.read(range))
        } else {
            let prefix = try file.read(start..<min(file.size,start+4096))
            pageSize = prefix.count == 4096 && !prefix.contains(10) && !prefix.contains(13) ? 4096 : 65536
            page = try file.page(at:start,limit:pageSize)
        }
        var text = String(bytes:page.1,encoding:.utf8)
        if !hex && (text == nil || page.1.contains(0)) {
            if file.modified { throw DocumentError.unsupportedEncoding }
            hex = true; try display(start); return
        }
        if hex {
            text = stride(from:0,to:page.1.count,by:16).map { i in
                let bytes = page.1[i..<min(i+16,page.1.count)]
                let codes = bytes.map { String(format:"%02X",$0) }.joined(separator:" ")
                let ascii = String(bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." })
                return String(format:"%012llX  ",Int64(start+i))+codes.padding(toLength:48,withPad:" ",startingAt:0)+"  "+ascii
            }.joined(separator:"\n")
        }
        shown = page.0; editor.string = text ?? ""; editor.isEditable = !hex
        editor.undoManager?.removeAllActions()
        editor.setSelectedRange(NSRange(location:0,length:0)); editor.scrollToBeginningOfDocument(nil)
        editor.sizeToFit()
        editor.setFrameSize(NSSize(width:max(editor.frame.width,scroll.contentSize.width),height:max(editor.frame.height,scroll.contentSize.height)))
        editor.scrollRangeToVisible(NSRange(location:0,length:0))
        jump.placeholderString = L.text(hex ? "Byte offset" : "Line number")
        slider.doubleValue = Double(shown.lowerBound)/Double(max(1,file.size))
        info.stringValue = (hex ? "HEX" : "UTF-8")+" · \(shown.lowerBound)–\(shown.upperBound) / \(file.size) B"
    }
    private func move(_ position: () -> Int) {
        guard !busy else { return }
        do { try commit(); try display(position()) } catch { NSApp.presentError(error) }
    }
    @objc private func previous() {
        move { previousOffsets.popLast() ?? max(0,shown.lowerBound-(hex ? 4096 : pageSize)) }
    }
    @objc private func next() {
        move {
            guard shown.upperBound < file.size else { return shown.lowerBound }
            previousOffsets.append(shown.lowerBound)
            return shown.upperBound
        }
    }
    @objc private func seek() { previousOffsets.removeAll(); move { Int(slider.doubleValue*Double(max(0,file.size-1))) } }
    @objc private func go() {
        guard let n = Int(jump.stringValue),n >= 0,!busy else { return }
        previousOffsets.removeAll()
        if hex { move { n }; return }
        do { try commit() } catch { NSApp.presentError(error); return }
        busy = true; editor.isEditable = false; info.stringValue = L.text("Finding line…")
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            let result = Result { try file.offset(line:n) }
            DispatchQueue.main.async { [self] in
                busy = false; editor.isEditable = true
                do { try display(result.get()) } catch { NSApp.presentError(error) }
            }
        }
    }
    @objc func saveFile() {
        guard !busy,!hex else { return }
        do {
            try commit()
            guard file.modified else { return }
            file = try file.save(); window?.isDocumentEdited = false; try display(shown.lowerBound)
        } catch { NSApp.presentError(error) }
    }
    func mayClose() -> Bool {
        guard !busy else { return false }
        guard pageChanged || file.modified else { return true }
        let alert = NSAlert(); alert.messageText = file.url.lastPathComponent
        for title in ["Save","Cancel","Discard Changes"] { alert.addButton(withTitle:L.text(title)) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: saveFile(); return !file.modified && !pageChanged
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { mayClose() }
    func windowWillClose(_ notification: Notification) { Self.openWindows.removeAll { $0 === self } }
}

extension WorkspaceController {
    @objc func openHex() {
        let panel = NSOpenPanel(); panel.directoryURL = root?.url
        if panel.runModal() == .OK,let url = panel.url { PagedWindow.showFile(url.resolvingSymlinksInPath(),hex:true) }
    }
}
