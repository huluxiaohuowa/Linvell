import AppKit
import LinvellCore

final class GitGraphView: NSView {
    let row: GitGraphRow
    let lanes: Int
    init(_ row: GitGraphRow,lanes: Int) {
        self.lanes = lanes
        self.row = row; super.init(frame:.zero); clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let center = bounds.midY
        let spacing = min(14,max(0,bounds.width-16)/CGFloat(max(1,lanes-1)))
        func x(_ lane: Int) -> CGFloat { 10+CGFloat(lane)*spacing }
        func color(_ lane: Int) -> NSColor {
            let palette: [NSColor] = [.systemBlue,Theme.accent,.systemPurple,.systemOrange,.systemPink,.systemTeal]
            return palette[lane % palette.count]
        }
        func edge(_ edge: GitGraphRow.Edge,top: CGFloat,bottom: CGFloat) {
            color(max(edge.from,edge.to)).setStroke(); let line = NSBezierPath(); line.lineWidth = 2
            line.move(to:NSPoint(x:x(edge.from),y:top))
            let mid = (top+bottom)/2
            line.curve(to:NSPoint(x:x(edge.to),y:bottom),controlPoint1:NSPoint(x:x(edge.from),y:mid),controlPoint2:NSPoint(x:x(edge.to),y:mid)); line.stroke()
        }
        row.upper.forEach { edge($0,top:0,bottom:center) }
        row.lower.forEach { edge($0,top:center,bottom:bounds.height) }
        Theme.canvas.setFill(); NSBezierPath(ovalIn:NSRect(x:x(row.lane)-5,y:center-5,width:10,height:10)).fill()
        color(row.lane).setStroke(); let circle = NSBezierPath(ovalIn:NSRect(x:x(row.lane)-4,y:center-4,width:8,height:8)); circle.lineWidth = 2; circle.stroke()
    }
}
