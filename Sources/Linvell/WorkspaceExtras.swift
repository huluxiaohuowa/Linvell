import AppKit
import LinvellCore

struct EditorBookmark: Codable,Equatable {
    let host: String?,path: String,line: Int
    static var saved: [EditorBookmark] {
        get { (try? JSONDecoder().decode([Self].self,from:UserDefaults.standard.data(forKey:"editorBookmarks") ?? Data())) ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue),forKey:"editorBookmarks") }
    }
    static func marks(for doc: OpenDocument) -> Set<Int> {
        Set(saved.filter { $0.host == doc.remote?.connection.host && $0.path == (doc.remote?.path ?? doc.fileURL?.path) }.map { $0.line-1 })
    }
}

extension WorkspaceController {
    @objc func toggleBookmark() {
        guard let current,let pane = activePane,let path = current.remote?.path ?? current.fileURL?.path else { NSSound.beep(); return }
        let mark = EditorBookmark(host:current.remote?.connection.host,path:path,line:current.lines.line(at:pane.textView.selectedRange().location)+1)
        var all = EditorBookmark.saved
        if let index = all.firstIndex(of:mark) { all.remove(at:index) } else { all.append(mark) }
        EditorBookmark.saved = all
        for pane in panes { pane.gutter.bookmarks = EditorBookmark.marks(for:pane.document); pane.gutter.needsDisplay = true }
    }
    @objc func nextBookmark() {
        guard let pane = activePane else { return }
        let row = pane.document.lines.line(at:pane.textView.selectedRange().location)
        let marks = pane.gutter.bookmarks.sorted()
        if let next = marks.first(where:{ $0 > row }) ?? marks.first { goToLine(next+1) }
    }
    @objc func showBookmarks() {
        guard let window else { return }
        let entries = EditorBookmark.saved.filter { $0.host == remoteConnection?.host }.map { mark in
            PickerOption(title:(mark.path as NSString).lastPathComponent+" · "+String(mark.line),detail:mark.path,invoke:{ [weak self] in
                guard let self,self.remoteConnection?.host == mark.host else { return }
                let jump = { [weak self] in self?.goToLine(mark.line); return }
                if let remote = self.remoteConnection { self.openRemote(mark.path,connection:remote,completion:jump) }
                else { self.open(URL(fileURLWithPath:mark.path),completion:jump) }
            })
        }
        picker = QuickPicker(title:L.text("Bookmarks"),options:entries,owner:window)
    }
    @objc func sendHTTPRequest() {
        guard let pane = activePane else { return }
        do {
            let request = try HTTPDocument.request(in:pane.textView.string,at:pane.textView.selectedRange().location)
            let alert = ThemedAlert(); alert.messageText = L.text("Send request from this Mac?")
            alert.informativeText = (request.httpMethod ?? "")+" "+(request.url?.absoluteString ?? "")
            alert.addButton(withTitle:L.text("Send")); alert.addButton(withTitle:L.text("Cancel"))
            if alert.runModal() == .alertFirstButtonReturn { HTTPResult.open(request) }
        } catch { show(error) }
    }
}

final class HTTPResult: NSObject,URLSessionDataDelegate,NSWindowDelegate,@unchecked Sendable {
    private static var active: [HTTPResult] = []
    static func owns(_ candidate: NSWindow?) -> Bool { active.contains { $0.window === candidate } }
    private let window = NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:530),styleMask:[.closable,.resizable,.titled,.miniaturizable],backing:.buffered,defer:false)
    private let output = NSTextView()
    private var session: URLSession?
    private var bytes = Data()
    private var limited = false
    static func open(_ request: URLRequest) {
        let result = HTTPResult()
        active.append(result); result.start(request)
    }
    private func start(_ request: URLRequest) {
        window.title = L.text("HTTP Response")+" · "+(request.url?.host ?? "")
        window.isReleasedWhenClosed = false; window.delegate = self; window.center()
        output.isEditable = false; output.isRichText = false; output.isVerticallyResizable = true
        output.autoresizingMask = [.width]; output.font = Theme.terminalFont; output.string = L.text("Sending…")
        let scroll = ResponsiveScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = output
        Theme.pin(scroll,in:window.contentView!)
        if let other = Self.active.dropLast().last { other.window.addTabbedWindow(window,ordered:.above) }
        window.makeKeyAndOrderFront(nil)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        session = URLSession(configuration:config,delegate:self,delegateQueue:.main)
        session?.dataTask(with:request).resume()
    }
    func urlSession(_ session: URLSession,task: URLSessionTask,willPerformHTTPRedirection response: HTTPURLResponse,newRequest request: URLRequest,completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession,dataTask: URLSessionDataTask,didReceive data: Data) {
        let capacity = 4194304-bytes.count
        bytes.append(data.prefix(capacity))
        if data.count > capacity { limited = true; dataTask.cancel() }
    }
    func urlSession(_ session: URLSession,task: URLSessionTask,didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate(); self.session = nil }
        if let error,!limited { output.string = error.localizedDescription; return }
        let response = task.response as? HTTPURLResponse
        let headers = response?.allHeaderFields.map { "\($0.key): \($0.value)" }.sorted().joined(separator:"\n") ?? ""
        output.string = "HTTP \(response?.statusCode ?? 0)\n"+headers+"\n\n"+String(decoding:bytes,as:UTF8.self)+(limited ? "\n… (4 MiB)" : "")
    }
    func windowWillClose(_ notification: Notification) { session?.invalidateAndCancel(); Self.active.removeAll { $0 === self } }
}
