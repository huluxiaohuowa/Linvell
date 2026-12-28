import AppKit
import LinvellCore

final class GitFileCell: NSTableCellView {
    let name = Theme.label("",size:13,weight:.medium)
    let path = Theme.label("",size:11,color:Theme.secondary)
    let badge = NSTextField(labelWithString:"")
    init(change: GitChange,staged: Bool = false) {
        super.init(frame:.zero); clipsToBounds = true
        let icon = FileIcon.view(for:URL(fileURLWithPath:change.path))
        name.stringValue = URL(fileURLWithPath:change.path).lastPathComponent; path.stringValue = (change.path as NSString).deletingLastPathComponent
        path.isHidden = path.stringValue.isEmpty
        let code = staged ? change.index : change.worktree
        let status: String,color: NSColor
        if change.conflicted { status = "Conflict"; color = .systemRed }
        else if change.index == "?" { status = "Untracked"; color = .systemTeal }
        else if code == "R" { status = "Renamed"; color = .systemBlue }
        else if code == "D" { status = "Deleted"; color = .systemRed }
        else if code == "A" { status = "Added"; color = .systemGreen }
        else { status = "Modified"; color = .systemOrange }
        badge.stringValue = L.text(status); badge.font = .systemFont(ofSize:10,weight:.semibold); badge.textColor = color
        badge.wantsLayer = true; badge.layer?.backgroundColor = color.withAlphaComponent(0.13).cgColor; badge.layer?.cornerRadius = 4
        badge.alignment = .center; badge.identifier = NSUserInterfaceItemIdentifier("Git.status")
        for field in [name,path,badge] {
            field.maximumNumberOfLines = 1; field.usesSingleLineMode = true
            field.lineBreakMode = field === path ? .byTruncatingMiddle : .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        }
        for view in [icon,name,path,badge] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),icon.centerYAnchor.constraint(equalTo:centerYAnchor),
            name.leadingAnchor.constraint(equalTo:icon.trailingAnchor,constant:10),name.centerYAnchor.constraint(equalTo:centerYAnchor,constant:path.stringValue.isEmpty ? 0 : -8),name.heightAnchor.constraint(equalToConstant:18),
            name.trailingAnchor.constraint(lessThanOrEqualTo:badge.leadingAnchor,constant:-8),
            badge.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),badge.centerYAnchor.constraint(equalTo:name.centerYAnchor),badge.heightAnchor.constraint(equalToConstant:20),
            badge.widthAnchor.constraint(equalToConstant:max(48,badge.intrinsicContentSize.width+12)),
            path.leadingAnchor.constraint(equalTo:name.leadingAnchor),path.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),path.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-5),path.heightAnchor.constraint(equalToConstant:16)
        ])
        setAccessibilityLabel(L.text(status)+" · "+change.path)
        toolTip = change.path
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class GitSelectionRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect:bounds.insetBy(dx:4,dy:1),xRadius:7,yRadius:7)
        Theme.accent.withAlphaComponent(isEmphasized ? 0.21 : 0.14).setFill()
        shape.fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

final class GitHistoryCell: NSTableCellView {
    static let height: CGFloat = 34
    private let subject = Theme.label("",size:13,weight:.medium)
    private let reference = Theme.label("",size:11,weight:.semibold)
    private let hashLabel = Theme.label("",size:11,color:Theme.secondary)
    private let author = Theme.label("",size:12,color:Theme.secondary)
    private let time = Theme.label("",size:11,color:Theme.secondary)
    private var graph: GitGraphView?
    private var graphWidth: CGFloat = 0

    private override init(frame: NSRect) {
        super.init(frame:frame)
        clipsToBounds = true
        for field in [subject,reference,hashLabel,author,time] {
            field.translatesAutoresizingMaskIntoConstraints = true
            field.maximumNumberOfLines = 1
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            addSubview(field)
        }
        hashLabel.font = .monospacedSystemFont(ofSize:11,weight:.regular)
        time.alignment = .right
        reference.alignment = .center
        reference.wantsLayer = true
        reference.layer?.cornerRadius = 9
    }

    convenience init(changedFiles: Int) {
        self.init(frame:.zero)
        subject.stringValue = L.text("Uncommitted Changes")
        reference.stringValue = L.format("%d changed files",changedFiles)
        reference.textColor = .systemOrange
        reference.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        setAccessibilityLabel(subject.stringValue+" · "+reference.stringValue)
    }

    convenience init(commit: GitCommit,row: GitGraphRow?,lanes: Int,incoming: Bool = false,outgoing: Bool = false) {
        self.init(frame:.zero)
        if let row {
            let view = GitGraphView(row,lanes:lanes)
            graph = view
            graphWidth = CGFloat(lanes)*14+8
            addSubview(view)
        }
        subject.stringValue = commit.subject
        hashLabel.stringValue = String(commit.hash.prefix(8))
        author.stringValue = commit.author
        time.stringValue = GitCommitTimeMode.current.display(commit.date)
        let refs = commit.refs.components(separatedBy:", ").filter { !$0.isEmpty }
        let name = refs.first?.replacingOccurrences(of:"HEAD -> ",with:"") ?? ""
        let sync = incoming ? "↓ "+L.text("To Pull") : outgoing ? "↑ "+L.text("To Push") : ""
        reference.stringValue = [sync,name+(refs.count > 1 ? " +\(refs.count-1)" : "")].filter { !$0.isEmpty }.joined(separator:" · ")
        let color: NSColor = commit.refs.contains("HEAD -> ") ? Theme.accent : .systemBlue
        reference.textColor = color
        reference.layer?.backgroundColor = color.withAlphaComponent(0.15).cgColor
        toolTip = commit.refs+"\n"+commit.author+" <"+commit.email+">\n"+commit.date+"\n"+commit.message
        setAccessibilityLabel(commit.subject+" · "+commit.author+" · "+commit.refs+" · "+sync)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width = bounds.width
        let rail = min(graphWidth,floor(width*0.22))
        graph?.frame = NSRect(x:6,y:0,width:rail,height:bounds.height)
        var left = 12+rail
        var right = width-12
        func place(_ field: NSTextField,_ size: CGFloat) {
            field.isHidden = size == 0 || field.stringValue.isEmpty
            guard !field.isHidden else { return }
            right -= size
            field.frame = NSRect(x:right,y:bounds.midY-8,width:size,height:16)
            right -= 12
        }
        place(time,width >= 560 ? (width >= 810 ? 154 : 100) : 0)
        place(author,width >= 680 ? min(155,floor(width*0.15)) : 0)
        place(hashLabel,width >= 440 ? 60 : 0)
        reference.isHidden = reference.stringValue.isEmpty
        if !reference.isHidden {
            let size = min(reference.intrinsicContentSize.width+16,floor((right-left)*0.42))
            reference.frame = NSRect(x:left,y:bounds.midY-9,width:max(0,size),height:18)
            left += size+8
        }
        subject.frame = NSRect(x:left,y:bounds.midY-9,width:max(0,right-left),height:18)
    }
}
