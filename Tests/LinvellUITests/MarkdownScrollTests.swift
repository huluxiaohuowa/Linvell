import XCTest
import AppKit
import WebKit
import LinvellCore
@testable import Linvell

final class MarkdownScrollTests: XCTestCase {
    func evaluate(_ script: String,in web: WKWebView) throws -> Any? {
        let done = expectation(description:"WebKit evaluation")
        var outcome: Result<Any,Error>?
        web.evaluateJavaScript(script,in:nil,in:.defaultClient) { result in outcome = result; done.fulfill() }
        wait(for:[done],timeout:10); return try XCTUnwrap(outcome).get()
    }
    func testSourceAndPreviewScrollTogetherInBothDirections() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("scroll.md")
        let content = (1...100).map { "# Section \($0)\n\n"+String(repeating:"Paragraph text for the native scrolling test. ",count:$0%6+1)+"\n\n" }.joined()
        try content.write(to:file,atomically:true,encoding:.utf8)
        let workspace = WorkspaceController(),doc = OpenDocument(try DocumentBuffer(url:file)); doc.markdownPreview = true
        defer { workspace.window?.orderOut(nil); workspace.recoveryTimer?.invalidate() }
        workspace.activate(doc); workspace.window?.contentView?.layoutSubtreeIfNeeded(); workspace.editors.adjustSubviews()
        let pane = try XCTUnwrap(workspace.activePane),preview = try XCTUnwrap(workspace.markdownView)
        let limit = Date().addingTimeInterval(10)
        while (preview.webView.url == nil || preview.webView.isLoading),Date() < limit { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
        RunLoop.current.run(until:Date().addingTimeInterval(0.2))
        pane.scroll.contentView.scroll(to:NSPoint(x:0,y:1200)); pane.scroll.reflectScrolledClipView(pane.scroll.contentView)
        RunLoop.current.run(until:Date().addingTimeInterval(0.25))
        let y = (try evaluate("window.scrollY",in:preview.webView) as? NSNumber)?.doubleValue ?? 0
        XCTAssertGreaterThan(y,100,"Scrolling source must move the rendered preview.")
        // Repeated scroll positions must not measure every block on each event.
        let reads = try evaluate("""
        (() => {
          const original = Element.prototype.getBoundingClientRect;
          let reads = 0;
          Element.prototype.getBoundingClientRect = function() { reads++; return original.call(this); };
          try {
            window.__linvellSourceScroll(40,.1);
            reads = 0;
            for (let i=41;i<90;i++) window.__linvellSourceScroll(i,i/400);
            return reads;
          } finally { Element.prototype.getBoundingClientRect = original; }
        })()
        """,in:preview.webView)
        XCTAssertEqual((reads as? NSNumber)?.intValue,0)
        _ = try evaluate("window.scrollTo(0,0)",in:preview.webView)
        RunLoop.current.run(until:Date().addingTimeInterval(0.25))
        XCTAssertLessThan(pane.scroll.contentView.bounds.minY,5,"Scrolling preview back to top must move the source too.")
    }
}

extension MarkdownScrollTests {
    func testOfflineMathChartsPatchingAndEditing() throws {
        _ = NSApplication.shared
        let panel = MarkdownPreview(root:FileManager.default.temporaryDirectory)
        let source = "# Title\n\nHello\n\n$x^2$\n\n```mermaid\ngraph TD\nA-->B\n```\n"
        panel.render(source)
        func poll(_ expression: String) -> Bool {
            let limit = Date().addingTimeInterval(8)
            repeat {
                RunLoop.current.run(until:Date().addingTimeInterval(0.1))
                if (try? evaluate(expression,in:panel.webView)) as? Bool == true { return true }
            } while Date() < limit
            return false
        }
        XCTAssertTrue(poll("!!document.querySelector('.katex')"))
        XCTAssertTrue(poll("!!document.querySelector('pre svg')"))
        _ = try evaluate("window.oldTitle=document.querySelector('h1');true",in:panel.webView)
        let updated = source.replacingOccurrences(of:"Hello",with:"Edited")
        panel.render(updated)
        XCTAssertTrue(poll("document.querySelector('p')?.textContent==='Edited' && window.oldTitle===document.querySelector('h1')"))
        let done = expectation(description:"write through")
        panel.onEdit = { body,version in
            let result = MarkdownTools.edit(body,text:updated,revision:version)
            XCTAssertEqual(result?.0,(updated as NSString).range(of:"Edited"))
            XCTAssertEqual(result?.1,"Modified")
            done.fulfill()
        }
        _ = try evaluate("(()=>{let p=document.querySelector('p');p.dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));p.textContent='Modified';p.dispatchEvent(new Event('blur'));return true})()",in:panel.webView)
        wait(for:[done],timeout:3)
    }
}
