import Foundation

extension GitHunk {
    /// Builds a patch against the current index. Unselected edits become context or disappear.
    /// The source range uses UTF-16 offsets, matching NSTextView and the split diff source map.
    public static func selection(in patch: String,range: NSRange,unstage: Bool) throws -> GitHunk {
        try selection(in:patch,ranges:[range],unstage:unstage)
    }

    public static func selection(in patch: String,ranges: [NSRange],unstage: Bool) throws -> GitHunk {
        let source = patch as NSString
        var selection = IndexSet()
        for range in ranges {
            guard range.location >= 0,range.location <= source.length,range.length >= 0,range.length <= source.length-range.location else { throw GitError.invalidPath }
            selection.insert(integersIn:range.location..<(range.location+max(1,range.length)))
        }
        var lines: [(String,NSRange)] = []
        source.enumerateSubstrings(in:NSRange(location:0,length:source.length),options:.byLines) { value,_,enclosing,_ in
            lines.append((value ?? "",enclosing))
        }
        guard !patch.contains("\ndiff --git "),let first = lines.firstIndex(where:{ $0.0.hasPrefix("@@ ") }) else {
            throw GitError.command("Select changed lines in one file's diff.")
        }
        let pattern = try NSRegularExpression(pattern:#"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@"#)
        var header = lines[..<first].map(\.0).filter { !$0.hasPrefix("index ") }
        if unstage,header.contains(where:{ $0.hasPrefix("rename from ") || $0.hasPrefix("copy from ") }),
           let target = header.first(where:{ $0.hasPrefix("+++ ") }).map({ String($0.dropFirst(4)) }) {
            // Partially unstaging content keeps the staged rename and edits the new index path.
            func side(_ prefix: String) -> String {
                if target.hasPrefix("\"b/") { return "\""+prefix+target.dropFirst(3) }
                if target.hasPrefix("b/") { return prefix+target.dropFirst(2) }
                return target
            }
            let a = side("a/"),b = side("b/")
            header.removeAll { $0.hasPrefix("diff --git ") || $0.hasPrefix("rename ") || $0.hasPrefix("copy ") || $0.hasPrefix("similarity index ") || $0.hasPrefix("dissimilarity index ") || $0.hasPrefix("--- ") || $0.hasPrefix("+++ ") }
            header.insert("diff --git "+a+" "+b,at:0)
            // The general reversal below swaps these back into old=a/new=b order.
            header += ["--- "+b,"+++ "+a]
        }
        if unstage {
            header = header.map { line in
                if line.hasPrefix("new file mode ") { return line.replacingOccurrences(of:"new file mode ",with:"deleted file mode ") }
                if line.hasPrefix("deleted file mode ") { return line.replacingOccurrences(of:"deleted file mode ",with:"new file mode ") }
                if line.hasPrefix("--- ") { return "+++ "+line.dropFirst(4) }
                if line.hasPrefix("+++ ") { return "--- "+line.dropFirst(4) }
                return line
            }
            if let a = header.firstIndex(where:{ $0.hasPrefix("+++ ") }),let b = header.firstIndex(where:{ $0.hasPrefix("--- ") }) { header.swapAt(a,b) }
        }
        var output: [String] = [],offset = 0,index = first,totalOld = 0,totalNew = 0
        while index < lines.count {
            let raw = lines[index].0 as NSString
            guard let match = pattern.firstMatch(in:raw as String,range:NSRange(location:0,length:raw.length)) else { index += 1; continue }
            func number(_ group: Int,_ fallback: Int) -> Int { match.range(at:group).location == NSNotFound ? fallback : Int(raw.substring(with:match.range(at:group))) ?? fallback }
            let start = number(unstage ? 3 : 1,0),count = number(unstage ? 4 : 2,1)
            let baseStart = start+(count == 0 ? 1 : 0)
            index += 1
            var body: [String] = [],oldCount = 0,newCount = 0,changed = false,lastEmitted = false
            while index < lines.count,!lines[index].0.hasPrefix("@@ ") {
                let (line,lineRange) = lines[index]; index += 1
                if line.hasPrefix("\\") { if lastEmitted { body.append(line) }; continue }
                guard let prefix = line.first,[" ","+","-"].contains(prefix) else { continue }
                let kind: Character = unstage ? (prefix == "+" ? "-" : prefix == "-" ? "+" : " ") : prefix
                let selected = selection.intersects(integersIn:lineRange.location..<NSMaxRange(lineRange))
                lastEmitted = false
                if kind == " " || (kind == "-" && !selected) {
                    body.append(" "+line.dropFirst()); lastEmitted = true; oldCount += 1; newCount += 1
                } else if selected {
                    body.append(String(kind)+line.dropFirst()); lastEmitted = true; changed = true
                    if kind == "-" { oldCount += 1 } else { newCount += 1 }
                }
            }
            if changed {
                let newStart = baseStart+offset
                output.append("@@ -\(oldCount == 0 ? baseStart-1 : baseStart),\(oldCount) +\(newCount == 0 ? newStart-1 : newStart),\(newCount) @@")
                output += body
                offset += newCount-oldCount
                totalOld += oldCount; totalNew += newCount
            }
        }
        guard !output.isEmpty else { throw GitError.command("Select added or removed lines first.") }
        if totalOld > 0,let index = header.firstIndex(of:"--- /dev/null"),let other = header.first(where:{ $0.hasPrefix("+++ ") }) {
            header[index] = "--- "+other.dropFirst(4)
        }
        if totalNew > 0,let index = header.firstIndex(of:"+++ /dev/null"),let other = header.first(where:{ $0.hasPrefix("--- ") }) {
            header[index] = "+++ "+other.dropFirst(4)
        }
        if !header.contains("--- /dev/null") { header.removeAll { $0.hasPrefix("new file mode ") } }
        if !header.contains("+++ /dev/null") { header.removeAll { $0.hasPrefix("deleted file mode ") } }
        return GitHunk(header:output[0],patch:(header+output).joined(separator:"\n")+"\n")
    }
}

extension GitRepository {
    public func restoreBlock(_ change: GitChange,patch: String,range: NSRange) throws {
        guard remote == nil,change.worktree == "M",!change.conflicted,change.originalPath == nil,
              !patch.contains("\nold mode "),!patch.contains("\r"),
              try diff(change,staged:false).utf8.elementsEqual(patch.utf8) else { throw GitError.invalidPath }
        let reverse = try GitHunk.selection(in:patch,range:range,unstage:true)
        try LocalHistory.shared.beforeDiscard(root:root,relative:change.path)
        _ = try run(["apply","--whitespace=nowarn","-"],input:Data(reverse.patch.utf8))
    }
}
