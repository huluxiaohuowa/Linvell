import Foundation

/// UTF-16 line starts; scrolling and cursor movement use binary search rather than rescanning prefixes.
public final class LineIndex {
    /// Keep a single pending shift after the last edit. Typing on the same
    /// line then changes one integer, even with millions of lines below it.
    public struct Starts: RandomAccessCollection, Equatable {
        fileprivate var offsets: [Int]
        fileprivate var boundary = 0
        fileprivate var shift = 0
        public var startIndex: Int { 0 }
        public var endIndex: Int { offsets.count }
        public subscript(position: Int) -> Int { offsets[position] + (position >= boundary ? shift : 0) }
        public static func == (lhs: Self,rhs: Self) -> Bool { lhs.elementsEqual(rhs) }

        fileprivate mutating func moveBoundary(to next: Int) {
            if shift != 0 {
                if next > boundary {
                    for i in boundary..<next { offsets[i] += shift }
                } else if next < boundary {
                    for i in next..<boundary { offsets[i] -= shift }
                }
            }
            boundary = next
        }
    }

    public private(set) var starts: Starts
    public init(_ text: String) {
        var offsets = [0]
        Self.scan(text,from:0,into:&offsets)
        starts = Starts(offsets:offsets)
    }
    @discardableResult private static func scan(_ text: String,from start: Int,into offsets: inout [Int]) -> Int {
        var offset = start
        // Valid UTF-8: a leading byte contributes one UTF-16 unit, or two
        // for a supplementary scalar. Continuation bytes contribute none.
        for byte in text.utf8 {
            if byte < 128 {
                offset += 1
                if byte == 10 { offsets.append(offset) }
            } else if byte >= 192 { offset += byte >= 240 ? 2 : 1 }
        }
        return offset-start
    }
    public func line(at offset: Int) -> Int {
        var lower = 0,upper = starts.count
        while lower < upper { let middle = (lower+upper)/2; if starts[middle] <= offset { lower = middle+1 } else { upper = middle } }
        return max(0,lower-1)
    }
    public func apply(range: NSRange,replacement: String) {
        let first = line(at:range.location)+1,last = line(at:NSMaxRange(range))+1
        var inserted: [Int] = []
        let length = Self.scan(replacement,from:range.location,into:&inserted)
        starts.moveBoundary(to:first)
        if first != last || !inserted.isEmpty {
            starts.offsets.replaceSubrange(first..<last,with:inserted)
            starts.boundary += inserted.count
        }
        starts.shift += length-range.length
    }
}
