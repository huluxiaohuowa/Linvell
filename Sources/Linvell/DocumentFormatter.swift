import AppKit
import LinvellCore

struct DocumentFormatter {
    let tool: URL
    let arguments: [String]
    static func resolve(_ url: URL) -> Self? {
        let options: [(String,[String])]
        switch url.pathExtension.lowercased() {
        case "rs": options = [("rustfmt",["--emit","stdout","--edition","2021"])]
        case "go": options = [("gofmt",[])]
        case "py","pyi": options = [("ruff",["format","--stdin-filename",url.path,"-"]),("black",["--quiet","--stdin-filename",url.path,"-"])]
        case "js","jsx","ts","tsx","mjs","cjs","json","jsonc","css","scss","html","vue","md","yaml","yml":
            options = [("prettier",["--stdin-filepath",url.path])]
        default: return nil
        }
        for (name,args) in options {
            if let tool = ToolCommand.executable(name) { return Self(tool:tool,arguments:args) }
        }
        return nil
    }
    func run(_ source:String,at url:URL) throws -> String {
        let result = try ToolCommand.run(tool,arguments:arguments,directory:url.deletingLastPathComponent(),
            input:Data(source.utf8),trimOutput:false,stdoutOnly:true,maximumOutputBytes:32*1024*1024)
        guard result.succeeded,!result.output.isEmpty || source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result.output
    }
    static func marks(_ before:String,_ after:String) -> IndexSet {
        guard before != after else { return [] }
        let a = before.components(separatedBy:"\n"),b = after.components(separatedBy:"\n")
        var marks = IndexSet()
        if a.count+b.count > 4000 {
            for i in b.indices where i >= a.count || a[i] != b[i] { marks.insert(i) }
            if a.count > b.count { marks.insert(b.count-1) }
            return marks
        }
        var removed = 0,inserted = 0
        let changes = b.difference(from:a)
        for edit in changes.removals.reversed() {
            guard case let .remove(index,_,_) = edit else { continue }
            while inserted < changes.insertions.count,case let .insert(i,_,_) = changes.insertions[inserted],i < index-removed+inserted { inserted += 1 }
            marks.insert(min(b.count-1,index-removed+inserted)); removed += 1
        }
        for case let .insert(index,_,_) in changes.insertions { marks.insert(index) }
        return marks
    }
}

extension WorkspaceController {
    func finishFormat(_ text:String,document:OpenDocument,tool:String) {
        let marks = DocumentFormatter.marks(document.buffer.text,text)
        if document.buffer.text != text { applyLanguageText(text,document:document) }
        for pane in panes where pane.document === document {
            pane.feedbackTimer?.cancel()
            pane.formatMarks = marks; pane.gutter.needsDisplay = true
            pane.feedback.stringValue = "  "+L.format("Formatted with %@ · %d lines",tool,marks.count)+"  "
            pane.feedback.backgroundColor = Theme.panel; pane.feedback.textColor = Theme.foreground; pane.feedback.isHidden = false
            let clear = DispatchWorkItem { [weak pane] in
                pane?.feedback.isHidden = true; pane?.formatMarks.removeAll(); pane?.gutter.needsDisplay = true
            }
            pane.feedbackTimer = clear
            DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:clear)
        }
    }
}
