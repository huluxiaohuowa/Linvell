import AppKit
import LinvellCore

/// Draws only the lines that fit in the minimap, sampling long documents.
final class EditorMinimap: NSView {
    weak var pane: EditorPane?
    private var codeMap: NSImage?
    private struct Row: Hashable {
        let palette: [UInt32],scale: CGFloat
        let text: String
        let colors: [SourceTokenKind?]
    }
    private static let rows: NSCache<WrappedRow,NSImage> = {
        let cache = NSCache<WrappedRow,NSImage>()
        cache.countLimit = 3072
        return cache
    }()
    private final class WrappedRow: NSObject {
        let value: Row
        init(_ row: Row) { value = row }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? WrappedRow)?.value == value }
    }
    private var palette: [UInt32] = []
    private var changedLines: [Int] = []
    private var searchLines: [Int] = []
    private var searchRevision = -1,findChange = -1
    private var gitRequest = UUID()
    private var codeMapScale: CGFloat = 0
    override var isFlipped: Bool { true }

    func invalidateCodeMap() {
        codeMap = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pane, bounds.height >= 4, bounds.width > 0 else { return }
        let scale = window?.backingScaleFactor ?? 1
        if codeMap?.size != bounds.size || codeMapScale != scale {
            codeMap = nil
        }
        if palette != Theme.palette || codeMapScale != scale {
            palette = Theme.palette; codeMap = nil
        }
        if codeMap == nil {
            let image = NSImage(size:bounds.size)
            image.lockFocusFlipped(true)
            drawCodeMap(for:pane)
            image.unlockFocus()
            codeMap = image
            codeMapScale = scale
        }
        codeMap?.draw(in:bounds,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        let lineCount = pane.document.lines.starts.count
        let mapHeight = CGFloat(min(lineCount,max(1,Int((bounds.height-2)/2))))*2
        func mark(_ row: Int,_ x: CGFloat,_ color: NSColor) {
            color.setFill()
            NSRect(x:x,y:CGFloat(row)*mapHeight/CGFloat(lineCount),width:3,height:3).fill()
        }
        updateSearch(pane.document)
        for row in searchLines { mark(row,bounds.width-8,.systemYellow) }
        for row in changedLines { mark(row,1,.systemGreen) }
        for issue in pane.document.codeDiagnostics.prefix(500) {
            mark(issue.range.start.line,bounds.width-4,issue.severity == 1 ? .systemRed : .systemOrange)
        }
        let top = pane.scrollAnchor.line-1
        let bottom = CGFloat(pane.lastVisibleSourceLine+1)
        let height = min(mapHeight,max(5,(bottom-top)*mapHeight/CGFloat(lineCount)))
        let y = min(mapHeight-height,max(0,top*mapHeight/CGFloat(lineCount)))
        let viewport = NSBezierPath(roundedRect:NSRect(x:2,y:y,width:bounds.width-4,height:height),xRadius:3,yRadius:3)
        Theme.foreground.withAlphaComponent(0.13).setFill()
        viewport.fill()
        Theme.foreground.withAlphaComponent(0.27).setStroke()
        viewport.stroke()
    }

    private func drawCodeMap(for pane: EditorPane) {
        let document = pane.document
        let starts = document.lines.starts
        let text = document.storage.string as NSString
        let slots = min(starts.count,max(1,Int((bounds.height-2)/2)))
        let rowHeight: CGFloat = 2
        let tokens = document.syntax.version == document.buffer.revision ? document.syntax.analysis.tokens : []
        Theme.secondary.withAlphaComponent(0.13).setFill()
        NSRect(x:0,y:0,width:1,height:bounds.height).fill()
        for slot in 0..<slots {
            let line = slot*starts.count/slots
            let start = starts[line]
            let end = min(start+80,line+1 < starts.count ? starts[line+1] : text.length)
            let y = CGFloat(slot)*rowHeight+1
            var tokenIndex = 0, high = tokens.count
            while tokenIndex < high {
                let mid = (tokenIndex+high)/2
                if NSMaxRange(tokens[mid].range) <= start { tokenIndex = mid+1 } else { high = mid }
            }
            var colors = [SourceTokenKind?]()
            for offset in start..<end {
                while tokenIndex < tokens.count,NSMaxRange(tokens[tokenIndex].range) <= offset { tokenIndex += 1 }
                colors.append(tokenIndex < tokens.count && tokens[tokenIndex].range.location <= offset ? tokens[tokenIndex].kind : nil)
            }
            let row = Row(palette:palette,scale:window?.backingScaleFactor ?? 1,text:text.substring(with:NSRange(location:start,length:end-start)),colors:colors)
            let image: NSImage
            let key = WrappedRow(row)
            if let cached = Self.rows.object(forKey:key) { image = cached }
            else {
                let value = NSMutableAttributedString(string:row.text,attributes:[.font:NSFont.monospacedSystemFont(ofSize:1.6,weight:.medium),.foregroundColor:Theme.secondary])
                for (i,color) in colors.enumerated() {
                    if let color { value.addAttribute(.foregroundColor,value:Theme.syntaxColor(color),range:NSRange(location:i,length:1)) }
                }
                image = NSImage(size:NSSize(width:68,height:2))
                image.lockFocusFlipped(true); value.draw(at:NSPoint(x:4,y:0)); image.unlockFocus()
                Self.rows.setObject(image,forKey:key)
            }
            image.draw(in:NSRect(x:0,y:y,width:68,height:2),from:.zero,operation:.sourceOver,fraction:0.85,respectFlipped:true,hints:nil)
        }
    }

    private func updateSearch(_ doc: OpenDocument) {
        let pasteboard = NSPasteboard(name:.find)
        guard findChange != pasteboard.changeCount || searchRevision != doc.buffer.revision else { return }
        findChange = pasteboard.changeCount; searchRevision = doc.buffer.revision; searchLines = []
        guard let query = pasteboard.string(forType:.string),!query.isEmpty,query.utf8.count < 1024 else { return }
        let rev = searchRevision,change = findChange,text = doc.buffer.text
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let source = text as NSString
            var offset = 0,locations = [Int]()
            while offset < source.length,locations.count < 1000 {
                let match = source.range(of:query,options:.caseInsensitive,range:NSRange(location:offset,length:source.length-offset))
                if match.location == NSNotFound { break }
                locations.append(match.location); offset = NSMaxRange(match)
            }
            DispatchQueue.main.async {
                guard let self,self.searchRevision == rev,self.findChange == change,self.pane?.document.buffer.revision == rev else { return }
                self.searchLines = locations.map { doc.lines.line(at:$0) }; self.needsDisplay = true
            }
        }
    }
    func refreshGit() {
        guard let doc = pane?.document,doc.remote == nil,let url = doc.buffer.url,!isHidden else { return }
        let request = UUID(); gitRequest = request
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let repo = GitRepository(root:url.deletingLastPathComponent())
            let args = ["diff","--no-ext-diff","--no-textconv","--no-color","-U0","HEAD","--",":(literal)"+url.lastPathComponent]
            guard let diff = try? repo.run(args,timeout:4) else { return }
            let marks = diff.split(separator:"\n").lazy.filter { $0.hasPrefix("@@ ") }.prefix(1000).compactMap { line -> Int? in
                guard let plus = line.firstIndex(of:"+") else { return nil }
                return Int(line[line.index(after:plus)...].prefix(while:{ $0.isNumber })).map { max(0,$0-1) }
            }
            let values = Array(marks)
            DispatchQueue.main.async {
                guard let self,self.gitRequest == request else { return }
                self.changedLines = values; self.needsDisplay = true
            }
        }
    }

    override func mouseDown(with event: NSEvent) { navigate(event) }
    override func mouseDragged(with event: NSEvent) { navigate(event) }

    private func navigate(_ event: NSEvent) {
        guard let pane else { return }
        let lines = pane.document.lines.starts.count
        let slots = min(lines,max(1,Int((bounds.height-2)/2)))
        let height = CGFloat(slots)*2
        let progress = max(0,min(1,convert(event.locationInWindow,from:nil).y/height))
        let line = min(lines,Int(progress*CGFloat(lines))+1)
        pane.scrollFromPreview(DocumentScrollAnchor(line:Double(line),progress:Double(progress)))
    }
}
