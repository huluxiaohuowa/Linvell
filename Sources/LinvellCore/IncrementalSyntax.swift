import Foundation

extension SourceAnalysis {
    /// Reuse the exact prefix and suffix only for lexical edits that cannot
    /// change block structure or enter/leave a multiline token.
    public func replacingLine(in text: String,path: String,range: NSRange,delta: Int) -> SourceAnalysis? {
        let ns = text as NSString
        guard range.location <= ns.length,NSMaxRange(range) <= ns.length else { return nil }
        let line = ns.lineRange(for:range)
        guard line.length < 8192,line.length >= delta else { return nil }
        let oldEnd = NSMaxRange(line)-delta
        guard isCode(line.location),isCode(oldEnd),
              !ignored.contains(where:{ $0.location >= line.location && $0.location < oldEnd }) else { return nil }
        let local = SourceSyntax.analyze(ns.substring(with:line),path:path)
        guard local.ignored.isEmpty else { return nil }
        var updated = SourceAnalysis()
        func shift(_ index: Int) -> Int { index < oldEnd ? index : index+delta }
        func moved(_ span: NSRange) -> NSRange {
            let start = shift(span.location)
            return NSRange(location:start,length:shift(NSMaxRange(span))-start)
        }
        for token in tokens where token.range.location < line.location {
            if NSMaxRange(token.range) > line.location { return nil }
            updated.tokens.append(token)
        }
        updated.tokens += local.tokens.map { SourceToken(range:NSRange(location:line.location+$0.range.location,length:$0.range.length),kind:$0.kind) }
        for token in tokens where token.range.location >= oldEnd {
            updated.tokens.append(SourceToken(range:moved(token.range),kind:token.kind))
        }
        updated.ignored = ignored.map(moved)
        updated.folds = folds.map { SourceFold(line:$0.line,endLine:$0.endLine,range:moved($0.range)) }
        for (a,b) in pairs { updated.pairs[shift(a)] = shift(b) }
        updated.bracketDepth = Dictionary(uniqueKeysWithValues:bracketDepth.map { (shift($0.key),$0.value) })
        return updated
    }
}
