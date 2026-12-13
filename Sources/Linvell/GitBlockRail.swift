import AppKit
import LinvellCore

final class GitBlockRail: NSView {
    struct Block {
        let source: NSRange
        let top, height: CGFloat
        let removed, added: Int
        var color: NSColor { removed == 0 ? .systemGreen : added == 0 ? .systemRed : .systemBlue }
    }
    var blocks = [Block]()
    var checked = IndexSet()
    var offset: CGFloat = 0 { didSet { needsDisplay = true } }
    var restore: ((NSRange) -> Void)?
    var toggle: (() -> Void)?
    var go: ((Int) -> Void)?
    var overview = false
    var totalHeight: CGFloat = 1
    override var isFlipped: Bool { true }
    private func position(_ block: Block) -> CGFloat {
        block.top * bounds.height / max(1,totalHeight)
    }
    override func draw(_ dirtyRect: NSRect) {
        for (i,b) in blocks.enumerated() {
            if overview {
                b.color.withAlphaComponent(0.7).setFill()
                NSRect(x:0,y:position(b),width:bounds.width,height:4).fill()
                continue
            }
            let y = b.top-offset,w = bounds.width
            guard y+b.height >= dirtyRect.minY,y <= dirtyRect.maxY else { continue }
            let left = y+(b.removed == 0 ? 0 : b.height),right = y+(b.added == 0 ? 0 : b.height)
            let path = NSBezierPath()
            path.move(to:NSPoint(x:0,y:y)); path.line(to:NSPoint(x:w,y:y)); path.line(to:NSPoint(x:w,y:right))
            path.curve(to:NSPoint(x:0,y:left),controlPoint1:NSPoint(x:w*0.55,y:right),controlPoint2:NSPoint(x:w*0.45,y:left))
            path.close(); b.color.withAlphaComponent(0.16).setFill(); path.fill()
            b.color.withAlphaComponent(0.4).setStroke(); path.lineWidth = 0.6; path.stroke()
            func icon(_ name: String,_ x: CGFloat) {
                guard let image = NSImage(systemSymbolName:name,accessibilityDescription:nil) else { return }
                image.draw(in:NSRect(x:x,y:y+2,width:15,height:15),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            }
            if restore != nil { icon("chevron.right.2",2) }
            if toggle != nil { icon(checked.contains(i) ? "checkmark.square.fill" : "square",23) }
        }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        if overview {
            if let i = blocks.indices.min(by:{ abs(position(blocks[$0])-p.y) < abs(position(blocks[$1])-p.y) }) { go?(i) }
            return
        }
        guard let i = blocks.firstIndex(where:{ p.y+offset >= $0.top && p.y+offset < $0.top+19 }) else { return }
        if p.x < 20 { restore?(blocks[i].source) }
        else if let toggle {
            if checked.contains(i) { checked.remove(i) } else { checked.insert(i) }
            needsDisplay = true; toggle()
        }
    }
}

final class GitBlockText: NSTextView {
    var bands = [GitBlockRail.Block]()
    var left = false
    override func drawBackground(in rect:NSRect) {
        super.drawBackground(in:rect)
        for b in bands where b.top+b.height >= rect.minY && b.top <= rect.maxY {
            guard left ? b.removed > 0 : b.added > 0 else { continue }
            b.color.withAlphaComponent(0.11).setFill()
            NSRect(x:rect.minX,y:b.top,width:rect.width,height:b.height).fill()
        }
    }
}
