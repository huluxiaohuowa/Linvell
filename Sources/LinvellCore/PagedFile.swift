import Foundation

/// Byte ranges stay on the open file descriptor until an edited page replaces them.
public final class PagedFile {
    private struct Piece {
        var range: Range<Int>
        let data: Data?
    }
    public let url: URL
    private let file: FileHandle
    private let stamp: [String]
    private var pieces: [Piece]
    public private(set) var size: Int
    public private(set) var modified = false
    private var checkpoints = [(line:1,offset:0)]
    private static func identity(_ url: URL) throws -> [String] {
        let attributes = try FileManager.default.attributesOfItem(atPath:url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw DocumentError.invalidRange }
        return [String(describing:attributes[.systemFileNumber]),String(describing:attributes[.size]),
                String((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)]
    }
    public init(url: URL) throws {
        self.url = url.resolvingSymlinksInPath()
        stamp = try Self.identity(self.url)
        file = try FileHandle(forReadingFrom:self.url)
        size = Int(try file.seekToEnd())
        pieces = [Piece(range:0..<size,data:nil)]
        guard try Self.identity(self.url) == stamp else { throw DocumentError.externalChange }
    }
    public static func needsPaging(_ url: URL) -> Bool {
        guard let attrs = try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
              attrs.isRegularFile == true,let size = attrs.fileSize,size >= 262144 else { return false }
        if size >= 16*1024*1024 { return true }
        guard let stream = try? FileHandle(forReadingFrom:url) else { return false }
        defer { try? stream.close() }
        var run = 0
        while let bytes = try? stream.read(upToCount:262144),!bytes.isEmpty {
            for byte in bytes {
                run = byte == 10 || byte == 13 ? 0 : run+1
                if run >= 262144 { return true }
            }
        }
        return false
    }
    private func slice(_ range: Range<Int>) -> [Piece] {
        var start = 0,result: [Piece] = []
        for part in pieces {
            if start >= range.upperBound { break }
            let end = start+part.range.count
            if range.lowerBound < end {
                let lower = part.range.lowerBound+max(0,range.lowerBound-start)
                let upper = part.range.lowerBound+min(end,range.upperBound)-start
                if lower < upper { result.append(Piece(range:lower..<upper,data:part.data)) }
            }
            start = end
        }
        return result
    }
    public func read(_ range: Range<Int>) throws -> Data {
        guard range.lowerBound >= 0,range.upperBound <= size else { throw DocumentError.invalidRange }
        var output = Data()
        for part in slice(range) {
            if let data = part.data { output.append(data[part.range]) }
            else {
                try file.seek(toOffset:UInt64(part.range.lowerBound))
                guard let bytes = try file.read(upToCount:part.range.count),bytes.count == part.range.count else { throw DocumentError.externalChange }
                output.append(bytes)
            }
        }
        return output
    }
    public func replace(_ range: Range<Int>,with bytes: Data) throws {
        guard range.lowerBound >= 0,range.upperBound <= size else { throw DocumentError.invalidRange }
        let added = bytes.isEmpty ? [] : [Piece(range:bytes.indices,data:bytes)]
        pieces = slice(0..<range.lowerBound)+added+slice(range.upperBound..<size)
        size += bytes.count-range.count
        modified = true
        while checkpoints.count > 1,checkpoints.last!.offset > range.lowerBound { checkpoints.removeLast() }
    }
    /// Seek lazily, retaining only every 1024th line. Never materialize the entire file.
    public func offset(line: Int) throws -> Int {
        guard line > 0 else { throw DocumentError.invalidRange }
        var (row,start) = checkpoints.last(where:{ $0.line <= line })!
        if row == line { return start }
        while start < size {
            let data = try read(start..<min(size,start+262144))
            for i in data.indices where data[i] == 10 {
                row += 1
                if row % 1024 == 1 && row > checkpoints.last!.line { checkpoints.append((row,start+i+1)) }
                if row == line { return start+i+1 }
            }
            start += data.count
        }
        return size
    }
    public func page(at byte: Int,limit: Int = 65536) throws -> (Range<Int>,Data) {
        var lower = min(max(0,byte),size)
        var upper = min(size,lower+max(8,limit))
        // Align both ends to scalar boundaries and keep CRLF together.
        func continuation(_ index: Int) throws -> Bool {
            guard index > 0,index < size else { return false }
            let pair = try read(index-1..<index+1)
            return pair[1] & 192 == 128 || (pair[1] == 10 && pair[0] == 13)
        }
        let original = lower
        while lower > original-3,try continuation(lower) { lower -= 1 }
        let cap = upper
        while upper > cap-3,try continuation(upper) { upper -= 1 }
        return (lower..<upper,try read(lower..<upper))
    }
    public func save() throws -> PagedFile {
        guard try Self.identity(url) == stamp else { throw DocumentError.externalChange }
        let fm = FileManager.default
        let dir = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:url,create:true)
        defer { try? fm.removeItem(at:dir) }
        let temp = dir.appendingPathComponent(url.lastPathComponent)
        guard fm.createFile(atPath:temp.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo:temp)
        defer { try? output.close() }
        for start in stride(from:0,to:size,by:1048576) {
            try output.write(contentsOf:read(start..<min(size,start+1048576)))
        }
        try output.synchronize()
        try output.close()
        guard try Self.identity(url) == stamp else { throw DocumentError.externalChange }
        _ = try fm.replaceItemAt(url,withItemAt:temp)
        return try PagedFile(url:url)
    }
}
