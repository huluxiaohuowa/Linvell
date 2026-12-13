// Similarity pairing and matched wrapped-row spacing adapted from FoldGit (MIT), copyright (c) 2026 dufu.
import AppKit
import LinvellCore

/// The columns share logical rows and row heights; source offsets still address the original patch.
final class GitSplitDiff: NSView {
    let oldText = GitBlockText(),newText = GitBlockText()
    private let oldScroll = GitReviewCodeScroll(),newScroll = GitReviewCodeScroll()
    private let panes = ResizablePanes()
    private var synchronizing = false
    private var wrapping = false
    private var patch = NSAttributedString(string:"")
    private var renderedWidth: CGFloat = -1
    private(set) var oldLines: [(display:NSRange,source:NSRange)] = []
    private(set) var newLines: [(display:NSRange,source:NSRange)] = []
    private(set) var rowHeights: [CGFloat] = []
    private(set) var measuredHeight: CGFloat = 60
    var continuous = false { didSet { oldScroll.continuous = continuous; newScroll.continuous = continuous; oldScroll.hasVerticalScroller = !continuous; newScroll.hasVerticalScroller = !continuous } }
    var onHeightChange: (() -> Void)?
    var visibleEditor: NSTextView { window?.firstResponder === oldText ? oldText : newText }

    private let before = Theme.label("Before",size:11,color:Theme.secondary,weight:.semibold)
    private let after = Theme.label("After",size:11,color:Theme.secondary,weight:.semibold)
    func setSides(staged:Bool?) {
        before.stringValue = staged.map { $0 ? "HEAD" : L.text("Index") } ?? L.text("Before")
        after.stringValue = staged.map { $0 ? L.text("Index") : L.text("Working Tree") } ?? L.text("After")
    }
    let rail = GitBlockRail()
    private let overview = GitBlockRail()
    private let summary = Theme.label("",size:11,color:Theme.secondary)
    private let applyButton = NSButton()
    private let previousFile = NSButton(),nextFile = NSButton()
    private let previousBlock = NSButton(),nextBlock = NSButton()
    var showsControls = true { didSet { updateActions() } }
    private var currentBlock = 0
    var moveFile: ((Int)->Void)? { didSet { updateActions() } }
    var apply: ((GitHunk?)->Void)? { didSet { updateActions() } }
    var unstaging = false { didSet { updateActions() } }
    private func updateActions() {
        previousFile.isHidden = !showsControls || moveFile == nil; nextFile.isHidden = previousFile.isHidden
        previousBlock.isHidden = !showsControls; nextBlock.isHidden = !showsControls
        rail.toggle = nil
        if showsControls,apply != nil { rail.toggle = { [weak self] in self?.updateActions() } }
        rail.needsDisplay = true
        applyButton.isHidden = !showsControls || apply == nil || rail.checked.isEmpty
        applyButton.title = L.text(unstaging ? "Unstage Checked" : "Stage Checked")+" (\(rail.checked.count))"
    }
    @objc private func applyChecked() {
        do { try apply?(GitHunk.selection(in:patch.string,ranges:rail.checked.map { rail.blocks[$0].source },unstage:unstaging)) }
        catch { NSAlert(error:error).runModal() }
    }
    private var totals = ""
    private func jump(_ index: Int) {
        let count = rail.blocks.count
        guard count > 0 else { return }
        currentBlock = (index+count)%count
        summary.stringValue = "\(currentBlock+1)/\(count)  "+totals
        let block = rail.blocks[currentBlock]
        newText.scrollToVisible(NSRect(x:newText.visibleRect.minX,y:max(0,block.top-28),width:1,height:min(300,block.height+56)))
    }
    @objc private func navigate(_ button: NSButton) {
        if abs(button.tag) == 2 { moveFile?(button.tag/2) }
        else { jump(currentBlock+button.tag) }
    }

    override init(frame: NSRect) {
        super.init(frame:frame)
        overview.overview = true; overview.go = { [weak self] in self?.jump($0) }
        rail.toolTip = L.text("Restore change or select for staging")
        applyButton.target = self; applyButton.action = #selector(applyChecked); applyButton.controlSize = .small
        updateActions()
        panes.firstMinimum = 120; panes.secondMinimum = 120
        for (text,scroll,title) in [(oldText,oldScroll,"Before"),(newText,newScroll,"After")] {
            text.isEditable = false; text.isRichText = false
            text.isVerticallyResizable = true; text.isHorizontallyResizable = true
            text.usesFindBar = true; text.isIncrementalSearchingEnabled = true
            text.textContainer?.widthTracksTextView = false
            text.textContainer?.containerSize = NSSize(width:100_000,height:CGFloat.greatestFiniteMagnitude)
            text.textContainerInset = NSSize(width:8,height:8)
            text.setAccessibilityLabel(L.text(title))
            scroll.documentView = text
            scroll.verticalRulerView = GitDiffLineRuler(scroll:scroll,editor:text,side:text === oldText ? 0 : 1)
            scroll.hasVerticalRuler = true; scroll.rulersVisible = true
            scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.drawsBackground = false
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self,selector:#selector(syncScroll(_:)),name:NSView.boundsDidChangeNotification,object:scroll.contentView)
            let heading = text === oldText ? before : after
            let column = NSView()
            let bar: NSStackView,body: NSView
            if text === newText {
                let buttons = [previousBlock,nextBlock,previousFile,nextFile]
                for (i,b) in buttons.enumerated() {
                    b.image = NSImage(systemSymbolName:"chevron."+["up","down","left","right"][i],accessibilityDescription:nil)
                    b.toolTip = L.text(["Previous Change","Next Change","Previous File","Next File"][i])
                    b.tag = [-1,1,-2,2][i]; b.target = self; b.action = #selector(navigate(_:)); b.isBordered = false
                }
                bar = Theme.stack([heading,NSView(),summary]+buttons,spacing:5)
                body = Theme.stack([rail,scroll,overview],spacing:0)
                rail.widthAnchor.constraint(equalToConstant:40).isActive = true
                overview.widthAnchor.constraint(equalToConstant:4).isActive = true
                for v in [rail,scroll,overview] { v.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true }
            } else {
                bar = Theme.stack([heading,NSView(),applyButton],spacing:4); body = scroll
            }
            bar.heightAnchor.constraint(equalToConstant:22).isActive = true
            Theme.pin(Theme.stack([bar,body],orientation:.vertical,spacing:3),in:column,inset:4)
            panes.addArrangedSubview(column)
        }
        Theme.pin(panes,in:self)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        panes.layoutSubtreeIfNeeded()
        let width = max(32,oldScroll.contentSize.width-16)+max(32,newScroll.contentSize.width-16)*0.371
        if wrapping,abs(width-renderedWidth) > 0.5 { rebuild(width:width) }
    }
    func setWrap(_ wrap: Bool) {
        guard wrapping != wrap else { return }
        wrapping = wrap
        rebuild(width:max(32,min(oldScroll.contentSize.width,newScroll.contentSize.width)-16))
    }
    func render(_ patch: NSAttributedString) {
        if !self.patch.string.utf8.elementsEqual(patch.string.utf8) {
            rail.checked.removeAll(); currentBlock = 0; updateActions()
        }
        self.patch = patch.copy() as! NSAttributedString
        rebuild(width:max(32,min(oldScroll.contentSize.width,newScroll.contentSize.width)-16))
    }
    private func rebuild(width: CGFloat) {
        let oldWidth = max(32,oldScroll.contentSize.width-16),newWidth = max(32,newScroll.contentSize.width-16)
        renderedWidth = oldWidth+newWidth*0.371
        var oldAnnotation: NSRange?,newAnnotation: NSRange?
        var rows: [(NSRange?,NSRange?)] = []
        var removed: [NSRange] = [],added: [NSRange] = []
        let source = patch.string as NSString
        var budget = InlineDiff.Budget()
        var groups: [(Range<Int>,NSRange,Int,Int)] = []
        var modified = IndexSet()
        func flush() {
            guard let first = removed.first ?? added.first,let last = added.last ?? removed.last else { return }
            let start = rows.count
            let old = removed.map { String(source.substring(with:$0).dropFirst()) }
            let new = added.map { String(source.substring(with:$0).dropFirst()) }
            for (a,b) in InlineDiff.pair(old,new,budget:&budget) { rows.append((a.map { removed[$0] },b.map { added[$0] })) }
            groups.append((start..<rows.count,NSUnionRange(first,last),old.count,new.count))
            if !old.isEmpty && !new.isEmpty { modified.insert(integersIn:start..<rows.count) }
            if oldAnnotation != nil || newAnnotation != nil { rows.append((oldAnnotation,newAnnotation)) }
            removed = []; added = []; oldAnnotation = nil; newAnnotation = nil
        }
        var inHunk = false
        source.enumerateSubstrings(in:NSRange(location:0,length:source.length),options:.byLines) { line,range,_,_ in
            guard let line else { return }
            if line.hasPrefix("diff --git ") { flush(); inHunk = false }
            if line.hasPrefix("@@ ") { flush(); inHunk = true; rows.append((range,range)) }
            else if inHunk && line.hasPrefix("-") { removed.append(range) }
            else if inHunk && line.hasPrefix("+") { added.append(range) }
            else if inHunk && line.hasPrefix("\\") {
                // Keep the EOF annotation on the side whose last line it describes.
                if !added.isEmpty { newAnnotation = range }
                else if !removed.isEmpty { oldAnnotation = range }
                else { rows.append((range,range)) }
            } else { flush(); rows.append((range,range)) }
        }
        flush()
        let font = Theme.editorFont
        let lineHeight = ceil(font.ascender-font.descender+font.leading)+4
        func lines(_ range: NSRange?,width: CGFloat) -> Int {
            guard wrapping,let range,range.length > 0 else { return 1 }
            let storage = NSTextStorage(attributedString:patch.attributedSubstring(from:range))
            let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = lineHeight; paragraph.maximumLineHeight = lineHeight
            paragraph.lineBreakMode = .byCharWrapping
            paragraph.defaultTabInterval = (" " as NSString).size(withAttributes:[.font:font]).width*4; paragraph.tabStops = []
            paragraph.baseWritingDirection = .leftToRight
            storage.addAttributes([.font:font,.paragraphStyle:paragraph],range:NSRange(location:0,length:storage.length))
            let manager = NSLayoutManager(),container = NSTextContainer(size:NSSize(width:width,height:CGFloat.greatestFiniteMagnitude))
            container.lineFragmentPadding = 5
            storage.addLayoutManager(manager); manager.addTextContainer(container); manager.ensureLayout(for:container)
            var count = 0
            manager.enumerateLineFragments(forGlyphRange:NSRange(location:0,length:manager.numberOfGlyphs)) { _,_,_,_,_ in count += 1 }
            return max(1,count)
        }
        let oldCounts = rows.map { lines($0.0,width:oldWidth) },newCounts = rows.map { lines($0.1,width:newWidth) }
        rowHeights = zip(oldCounts,newCounts).map { CGFloat(max($0,$1))*lineHeight }
        var offsets: [CGFloat] = [8]
        for h in rowHeights { offsets.append(offsets.last!+h) }
        rail.blocks = groups.map { rows,source,a,b in
            GitBlockRail.Block(source:source,top:offsets[rows.lowerBound],height:offsets[rows.upperBound]-offsets[rows.lowerBound],removed:a,added:b)
        }
        oldText.left = true; oldText.bands = rail.blocks; newText.bands = rail.blocks
        overview.totalHeight = offsets.last!+8; overview.blocks = rail.blocks; overview.needsDisplay = true; rail.needsDisplay = true
        totals = "+\(groups.reduce(0) { $0+$1.3 })  −\(groups.reduce(0) { $0+$1.2 })"
        summary.stringValue = groups.isEmpty ? "" : "\(currentBlock+1)/\(groups.count)  "+totals
        func column(old: Bool) -> (NSMutableAttributedString,[(NSRange,NSRange)]) {
            let value = NSMutableAttributedString(),counts = old ? oldCounts : newCounts
            var mapping: [(NSRange,NSRange)] = []
            for (index,row) in rows.enumerated() {
                let range = old ? row.0 : row.1,start = value.length
                if let range { value.append(patch.attributedSubstring(from:range)); mapping.append((NSRange(location:start,length:range.length),range)) }
                value.append(NSAttributedString(string:"\n",attributes:[.font:font]))
                if modified.contains(index) {
                    value.enumerateAttribute(.backgroundColor,in:NSRange(location:start,length:value.length-start)) { color,r,_ in
                        let strong = ((color as? NSColor)?.alphaComponent ?? 0) > 0.16
                        value.addAttribute(.backgroundColor,value:NSColor.systemBlue.withAlphaComponent(strong ? 0.32 : 0.13),range:r)
                    }
                }
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = lineHeight; paragraph.maximumLineHeight = lineHeight
                paragraph.lineBreakMode = .byCharWrapping; paragraph.baseWritingDirection = .leftToRight
                paragraph.defaultTabInterval = (" " as NSString).size(withAttributes:[.font:font]).width*4; paragraph.tabStops = []
                paragraph.paragraphSpacing = max(0,rowHeights[index]-CGFloat(counts[index])*lineHeight)
                value.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:start,length:value.length-start))
            }
            return (value,mapping)
        }
        let left = column(old:true),right = column(old:false)
        oldLines = left.1; newLines = right.1
        for (text,scroll,value,columnWidth) in [(oldText,oldScroll,left.0,oldWidth),(newText,newScroll,right.0,newWidth)] {
            let selection = text.selectedRange()
            text.backgroundColor = Theme.liveCanvas
            text.isHorizontallyResizable = !wrapping; text.autoresizingMask = wrapping ? .width : []
            text.textContainer?.widthTracksTextView = false
            text.textContainer?.containerSize = NSSize(width:wrapping ? columnWidth : 100_000,height:CGFloat.greatestFiniteMagnitude)
            scroll.hasHorizontalScroller = !wrapping
            text.textStorage?.setAttributedString(value)
            text.minSize = .zero
            text.setFrameSize(NSSize(width:max(1,scroll.contentSize.width),height:rowHeights.reduce(0,+)+20))
            if !wrapping { text.sizeToFit() }
            text.setSelectedRange(NSRange(location:min(selection.location,value.length),length:min(selection.length,max(0,value.length-selection.location))))
            scroll.verticalRulerView?.needsDisplay = true
        }
        let height = max(60,rowHeights.reduce(0,+)+66+(wrapping ? 0 : 16))
        if abs(measuredHeight-height) > 1 { measuredHeight = height; onHeightChange?() }
    }
    func sourceSelection(allowCaret: Bool = false) -> NSRange? {
        let left = oldText.selectedRange(),right = newText.selectedRange()
        let useOld = window?.firstResponder === oldText || (window?.firstResponder !== newText && left.length > 0)
        let selection = useOld ? left : right
        let mapping = useOld ? oldLines : newLines
        if selection.length == 0 {
            guard allowCaret,let line = mapping.first(where:{ NSLocationInRange(selection.location,$0.display) }) else { return nil }
            return NSRange(location:line.source.location+selection.location-line.display.location,length:0)
        }
        let selected = mapping.filter { NSIntersectionRange(selection,$0.display).length > 0 }
        guard let first = selected.first,let last = selected.last else { return nil }
        for (a,b) in zip(selected,selected.dropFirst()) where NSMaxRange(a.source)+1 != b.source.location { return nil }
        let start = first.source.location+max(0,selection.location-first.display.location)
        let end = last.source.location+min(last.display.length,NSMaxRange(selection)-last.display.location)
        return NSRange(location:start,length:end-start)
    }
    @objc private func syncScroll(_ notification: Notification) {
        rail.offset = newScroll.contentView.bounds.minY
        guard !synchronizing,!continuous,let source = notification.object as? NSClipView else { return }
        let other = source === oldScroll.contentView ? newScroll : oldScroll
        synchronizing = true
        other.contentView.scroll(to:NSPoint(x:other.contentView.bounds.minX,y:source.bounds.minY)); other.reflectScrolledClipView(other.contentView)
        synchronizing = false
    }
}
