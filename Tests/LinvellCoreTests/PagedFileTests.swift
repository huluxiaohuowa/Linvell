import XCTest
@testable import LinvellCore

final class PagedFileTests: XCTestCase {
    func testPagedUTF8ReadEditSaveAndConflict() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:url) }
        let data = Data(String(repeating:"A😃中文\r\n",count:20000).utf8)
        try data.write(to:url)
        let file = try PagedFile(url:url)
        var read = Data()
        while read.count < file.size {
            let page = try file.page(at:read.count,limit:4096)
            XCTAssertEqual(page.0.lowerBound,read.count)
            XCTAssertNotNil(String(bytes:page.1,encoding:.utf8))
            XCTAssertNotEqual(page.1.last,13)
            read.append(page.1)
        }
        XCTAssertEqual(read,data)
        XCTAssertEqual(try file.offset(line:8193),8192*13)
        try file.replace(0..<1,with:Data("new".utf8))
        XCTAssertEqual(try file.offset(line:8193),8192*13+2)
        try file.replace(file.size-2..<file.size,with:Data())
        var expected = Data("new".utf8); expected.append(data.dropFirst().dropLast(2))
        let reopened = try file.save()
        XCTAssertEqual(try Data(contentsOf:url),expected)
        try reopened.replace(0..<3,with:Data("other".utf8))
        try Data("external".utf8).write(to:url,options:.atomic)
        XCTAssertThrowsError(try reopened.save())
        XCTAssertEqual(try Data(contentsOf:url),Data("external".utf8))
    }
}

extension PagedFileTests {
    func testHTTPSelectionHeadersAndBody() throws {
        let text = "GET https://example.org/a\n### POST\nPOST https://example.org/b\nContent-Type: application/json\n\n{}"
        let request = try HTTPDocument.request(in:text,at:text.utf16.count)
        XCTAssertEqual(request.url?.path,"/b")
        XCTAssertEqual(request.httpMethod,"POST")
        XCTAssertEqual(request.httpBody,Data("{}".utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField:"Content-Type"),"application/json")
        XCTAssertThrowsError(try HTTPDocument.request(in:"GET file:///test",at:0))
    }
    func testIncrementalHighlightMatchesFullAnalysis() throws {
        let old = "func run() {\n  let number = 10\n  print(number)\n}\n"
        let fresh = old.replacingOccurrences(of:"let number",with:"let numbers")
        let offset = (fresh as NSString).range(of:"numbers").location+6
        let analysis = SourceSyntax.analyze(old,path:"a.swift")
        let updated = try XCTUnwrap(analysis.replacingLine(in:fresh,path:"a.swift",range:NSRange(location:offset,length:1),delta:1))
        let full = SourceSyntax.analyze(fresh,path:"a.swift")
        XCTAssertEqual(updated.tokens.map(\.range),full.tokens.map(\.range))
        XCTAssertEqual(updated.tokens.map(\.kind),full.tokens.map(\.kind))
        XCTAssertEqual(updated.pairs,full.pairs)
        XCTAssertEqual(updated.folds,full.folds)
        XCTAssertEqual(updated.bracketDepth,full.bracketDepth)
    }
    func testEnvironmentDiscovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        for name in [".conda",".venv"] {
            let dir = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at:dir.appendingPathComponent("bin"),withIntermediateDirectories:true)
            try Data().write(to:dir.appendingPathComponent(name == ".conda" ? "conda-meta" : "pyvenv.cfg"))
            let python = dir.appendingPathComponent("bin/python")
            try FileManager.default.createSymbolicLink(at:python,withDestinationURL:URL(fileURLWithPath:"/bin/sh"))
            XCTAssertEqual(RunTasks.python(at:root)?.path,python.path)
        }
    }
}
