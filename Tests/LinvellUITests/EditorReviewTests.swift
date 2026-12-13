import AppKit
import XCTest
import LinvellCore
@testable import Linvell

final class EditorReviewTests: XCTestCase {
    func testFindCyclesAndOutlineFollowsCaret() {
        _ = NSApplication.shared
        let board = NSPasteboard(name:.find),prior = board.string(forType:.string)
        defer { board.clearContents(); if let prior { board.setString(prior,forType:.string) } }
        let doc = OpenDocument(DocumentBuffer(text:"🐱 config\nConfig\nconfig"))
        let pane = EditorPane(document:doc,vim:false)
        pane.finder.field.stringValue = "config"; pane.finder.show()
        let limit = Date().addingTimeInterval(2)
        while pane.finder.matches.isEmpty && Date() < limit { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(pane.finder.matches.count,3)
        pane.finder.move(-1)
        XCTAssertEqual(pane.textView.selectedRange().location,doc.lines.starts[2])
        pane.finder.close()
        doc.syntax.scopes = [.init(row:0,end:2,title:"outer"),.init(row:1,end:1,title:"inner")]
        pane.scopeList.isHidden = false; pane.trackScope(rebuild:true)
        XCTAssertEqual(pane.scopeList.indexOfSelectedItem,1)
        pane.textView.setSelectedRange(NSRange(location:doc.lines.starts[1],length:0)); pane.trackScope()
        XCTAssertEqual(pane.scopeList.indexOfSelectedItem,2)
    }
    func testBlockOffsetsStayAligned() {
        _ = NSApplication.shared
        let patch = "@@ -1,3 +1,4 @@\n-old\n+new\n same\n+extra\n end\n"
        let split = GitSplitDiff(frame:NSRect(x:0,y:0,width:940,height:460))
        split.render(GitDiffRendering.styled(patch,path:"test.swift"))
        XCTAssertEqual(split.rail.blocks.map(\.removed),[1,0])
        XCTAssertEqual(split.rail.blocks.map(\.added),[1,1])
        XCTAssertEqual(split.rail.blocks.map { (patch as NSString).substring(with:$0.source) },["-old\n+new","+extra"])
        split.setWrap(true)
        XCTAssertEqual(split.rail.blocks.last?.top,8+split.rowHeights.prefix(3).reduce(0,+))
    }
    func testFormatterOutputAndMarks() throws {
        XCTAssertEqual(DocumentFormatter.marks("a\nb\nc","a\nB\nc"),IndexSet(integer:1))
        XCTAssertEqual(DocumentFormatter.marks("a\nb","a\nx\nb"),IndexSet(integer:1))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sample.go")
        let tool = DocumentFormatter(tool:URL(fileURLWithPath:"/bin/sh"),arguments:["-c","echo warning >&2; cat"])
        XCTAssertEqual(try tool.run("  text\n",at:file),"  text\n")
        if let go = DocumentFormatter.resolve(file) {
            XCTAssertEqual(try go.run("package main\nfunc main(){}",at:file),"package main\n\nfunc main() {}\n")
        }
    }
}
