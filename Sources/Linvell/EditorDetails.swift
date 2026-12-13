import AppKit
import LinvellCore
import CoreImage

final class EditorBackdrop: NSView {
    private static let cache = NSCache<NSString,NSImage>()
    private var image: NSImage?
    func refresh() {
        let prefs = UserDefaults.standard
        guard let path = prefs.string(forKey:"editorWallpaper"),!NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else {
            image = nil; needsDisplay = true; return
        }
        let radius = prefs.object(forKey:"backgroundBlur") as? Double ?? 12
        let key = (path+"|"+String(radius)) as NSString
        alphaValue = (prefs.object(forKey:"backgroundOpacity") as? Double ?? 12)/100
        if let cached = Self.cache.object(forKey:key) { image = cached; needsDisplay = true; return }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let url = URL(fileURLWithPath:path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2400] as CFDictionary) else { return }
            let input = CIImage(cgImage:thumb)
            let output = input.clampedToExtent().applyingGaussianBlur(sigma:radius)
            guard let cg = CIContext().createCGImage(output,from:input.extent) else { return }
            DispatchQueue.main.async {
                guard prefs.string(forKey:"editorWallpaper") == path,(prefs.object(forKey:"backgroundBlur") as? Double ?? 12) == radius else { return }
                let image = NSImage(cgImage:cg,size:.zero)
                Self.cache.countLimit = 2; Self.cache.setObject(image,forKey:key)
                self?.image = image; self?.needsDisplay = true
            }
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let image,image.size.width > 0,image.size.height > 0 else { return }
        let factor = max(bounds.width/image.size.width,bounds.height/image.size.height)
        let w = image.size.width*factor,h = image.size.height*factor
        image.draw(in:NSRect(x:bounds.midX-w/2,y:bounds.midY-h/2,width:w,height:h))
    }
}

struct StickyScope {
    let row: Int,end: Int,title: String
    static func collect(_ text: String,analysis: SourceAnalysis,path: String,starts: LineIndex.Starts? = nil) -> [StickyScope] {
        let lines = starts ?? LineIndex(text).starts,ns = text as NSString
        var result = [StickyScope]()
        for fold in analysis.folds.prefix(12000) {
            let start = lines[fold.line],end = min(start+140,lines[fold.line+1])
            let label = ns.substring(with:NSRange(location:start,length:end-start)).trimmingCharacters(in:.whitespacesAndNewlines)
            if !label.isEmpty { result.append(.init(row:fold.line,end:fold.endLine,title:label)) }
        }
        if ["md","markdown","mdown"].contains((path as NSString).pathExtension.lowercased()) {
            var stack = [(Int,Int,String)](),fenced = false
            for row in 0...lines.count {
                let label = row == lines.count ? "" : ns.substring(with:NSRange(location:lines[row],length:min(140,(row+1 < lines.count ? lines[row+1] : ns.length)-lines[row]))).trimmingCharacters(in:.whitespacesAndNewlines)
                if label.hasPrefix("```") || label.hasPrefix("~~~") { fenced.toggle() }
                let level = label.prefix(while:{ $0 == "#" }).count
                guard row == lines.count || (!fenced && (1...6).contains(level) && label.dropFirst(level).first == " ") else { continue }
                while let last = stack.last,last.0 >= level { result.append(.init(row:last.1,end:row-1,title:last.2)); stack.removeLast() }
                stack.append((level,row,label))
            }
        }
        return result.sorted { $0.row < $1.row }
    }
}

extension EditorPane {
    func refreshSticky() {
        guard PreferencesSync.value("stickyHeaders") == "true",document.syntax.version == document.buffer.revision,
              !document.syntax.scopes.isEmpty,scroll.contentView.bounds.minY > 1 else { sticky.isHidden = true; return }
        let first = Int(scrollAnchor.line)-1
        let selected = document.syntax.scopes.last { $0.row < first && first < $0.end }
        guard let selected else { sticky.isHidden = true; return }
        sticky.isHidden = false; sticky.tag = selected.row
        sticky.title = "  ↑  "+selected.title
        sticky.contentTintColor = Theme.accent; sticky.layer?.backgroundColor = Theme.panel.cgColor
    }
    @objc func jumpSticky() {
        let row = sticky.tag
        guard document.lines.starts.indices.contains(row) else { return }
        jumpTo(row)
    }
    func jumpTo(_ row: Int) {
        let start = document.lines.starts[row]
        textView.setSelectedRange(NSRange(location:start,length:0))
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !scroll.windowIsVisible {
            textView.scrollRangeToVisible(textView.selectedRange())
        } else {
            let rect = textView.layoutManager!.boundingRect(forGlyphRange:textView.layoutManager!.glyphRange(forCharacterRange:NSRange(location:start,length:min(1,document.storage.length-start)),actualCharacterRange:nil),in:textView.textContainer!)
            let point = NSPoint(x:0,y:max(0,min(rect.minY-scroll.contentSize.height*0.3,textView.frame.height-scroll.contentSize.height)))
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14; context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                scroll.contentView.animator().setBoundsOrigin(point)
            }
        }
        window?.makeFirstResponder(textView)
    }
}
private extension NSScrollView {
    var windowIsVisible: Bool { window?.isVisible == true }
}

extension EditorTextView {
    private static let swatchPattern = try! NSRegularExpression(pattern:#"(?i)(?<![\w])#([a-f0-9]{8}|[a-f0-9]{6}|[a-f0-9]{4}|[a-f0-9]{3})(?![\w])"#)
    func drawDetails(_ rect: NSRect) {
        guard let document,let manager = layoutManager,let container = textContainer else { return }
        let colors = PreferencesSync.value("colorSwatches") == "true"
        guard colors || !document.inlineHints.isEmpty else { return }
        let origin = textContainerOrigin
        let glyphs = manager.glyphRange(forBoundingRect:rect.offsetBy(dx:-origin.x,dy:-origin.y),in:container)
        let visible = manager.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
        let text = string as NSString
        guard visible.length > 0,NSMaxRange(visible) <= text.length else { return }
        if colors {
            for match in Self.swatchPattern.matches(in:string,range:visible).prefix(100) {
                var hex = text.substring(with:match.range(at:1))
                if hex.count <= 4 { hex = hex.map { String(repeating:String($0),count:2) }.joined() }
                guard let value = UInt32(hex.prefix(6),radix:16) else { continue }
                let box = manager.boundingRect(forGlyphRange:manager.glyphRange(forCharacterRange:match.range,actualCharacterRange:nil),in:container)
                Theme.color(value).setFill()
                NSBezierPath(roundedRect:NSRect(x:origin.x+box.minX,y:origin.y+box.maxY-3,width:box.width,height:3),xRadius:1.5,yRadius:1.5).fill()
            }
        }
        guard PreferencesSync.value("inlineHints") == "true",!document.inlineHints.isEmpty else { return }
        for row in document.lines.line(at:visible.location)...document.lines.line(at:NSMaxRange(visible)) {
            guard let hint = document.inlineHints[row] else { continue }
            let end = row+1 < document.lines.starts.count ? document.lines.starts[row+1]-1 : text.length
            guard end > document.lines.starts[row],NSLocationInRange(end-1,visible) else { continue }
            let box = manager.boundingRect(forGlyphRange:manager.glyphRange(forCharacterRange:NSRange(location:end-1,length:1),actualCharacterRange:nil),in:container)
            let x = origin.x+box.maxX+12
            guard x+40 < bounds.maxX else { continue }
            (hint as NSString).draw(in:NSRect(x:x,y:origin.y+box.minY,width:bounds.maxX-x,height:box.height),withAttributes:[.font:NSFont.systemFont(ofSize:max(10,Theme.fontSize-2)),.foregroundColor:Theme.secondary])
        }
    }
}
