import AppKit
import LinvellCore

/// File and hunk actions live alongside the selectable patch in both review modes.
final class GitPatchTextView: NSTextView {
    var apply: ((GitHunk?) -> Void)?
    var unstaging = false
    // Extend the patch tint into empty space without adding selectable padding.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in:rect)
        guard let layoutManager,let textContainer,let textStorage else { return }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect:rect.offsetBy(dx:-origin.x,dy:-origin.y),in:textContainer)
        layoutManager.enumerateLineFragments(forGlyphRange:glyphs) { _,used,_,range,_ in
            let index = layoutManager.characterIndexForGlyph(at:range.location)
            guard index < textStorage.length,
                  let tint = textStorage.attribute(.backgroundColor,at:index,effectiveRange:nil) as? NSColor else { return }
            tint.withAlphaComponent(0.13).setFill()
            let row = used.insetBy(dx:textContainer.lineFragmentPadding,dy:0).offsetBy(dx:origin.x,dy:origin.y)
            NSRect(x:0,y:row.minY,width:row.minX,height:row.height).intersection(rect).fill()
            NSRect(x:row.maxX,y:row.minY,width:max(0,self.bounds.width-row.maxX),height:row.height).intersection(rect).fill()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for:event) ?? NSMenu()
        guard apply != nil else { return menu }
        menu.addItem(.separator())
        for (title,selector) in [(unstaging ? "Unstage Selected Lines" : "Stage Selected Lines",#selector(applyLines)),
                                 (unstaging ? "Unstage Hunk" : "Stage Hunk",#selector(applyHunk)),
                                 (unstaging ? "Unstage File" : "Stage File",#selector(applyFile))] {
            let item = NSMenuItem(title:L.text(title),action:selector,keyEquivalent:"")
            item.target = self; menu.addItem(item)
        }
        return menu
    }
    @objc func applyLines() {
        do { apply?(try GitHunk.selection(in:string,range:selectedRange(),unstage:unstaging)) }
        catch { if let window { Theme.errorAlert(error).beginSheetModal(for:window) } }
    }
    @objc func applyHunk() {
        let source = string as NSString
        let position = selectedRange().location
        var location = 0
        for hunk in GitHunk.parse(string) {
            let range = source.range(of:hunk.header,options:[],range:NSRange(location:location,length:source.length-location))
            guard range.location != NSNotFound else { continue }
            location = NSMaxRange(range)
            let next = source.range(of:"\n@@ ",options:[],range:NSRange(location:location,length:source.length-location))
            if position >= range.location && (next.location == NSNotFound || position <= next.location) {
                // The callback accepts an index-directed patch, so reverse selected hunk lines here too.
                do { apply?(try GitHunk.selection(in:string,range:NSRange(location:range.location,length:(next.location == NSNotFound ? source.length : next.location)-range.location),unstage:unstaging)) }
                catch { if let window { Theme.errorAlert(error).beginSheetModal(for:window) } }
                return
            }
        }
    }
    @objc func applyFile() { apply?(nil) }
}
