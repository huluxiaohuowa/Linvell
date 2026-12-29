import AppKit
import LinvellCore

extension OpenDocument {
    func rememberSavedVersion(_ reason:String) {
        guard let path = remote?.path ?? fileURL?.path,previewURL == nil else { return }
        guard buffer.isModified || reason == "External" else { return }
        let text = buffer.savedText,host = remote?.connection.host
        guard text.utf8.count <= 32*1024*1024 else { return }
        let ending = buffer.lineEnding,encoding = buffer.encoding,bom = buffer.hasBOM
        var bytes = text.replacingOccurrences(of:"\n",with:ending).data(using:encoding) ?? Data(text.utf8)
        if bom { bytes.insert(contentsOf:encoding == .utf8 ? [0xEF,0xBB,0xBF] : encoding == .utf16LittleEndian ? [0xFF,0xFE] : [0xFE,0xFF],at:0) }
        try? LocalHistory.shared.record(bytes,path:path,host:host,reason:reason)
    }
}

extension WorkspaceController {
    @objc func showHistory() {
        guard let window,let doc = current,let path = doc.remote?.path ?? doc.fileURL?.path else { return }
        let versions = LocalHistory.shared.entries(path,host:doc.remote?.connection.host)
        let options = versions.map { url in
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date()
            let reason = url.deletingPathExtension().pathExtension
            return PickerOption(title:date.formatted(date:.abbreviated,time:.standard)+" · "+L.text(reason),detail:path) { [weak self,weak doc] in
                guard let self,let doc,self.current === doc else { return }
                do { try self.compareVersion(url,doc:doc) } catch { self.show(error) }
            }
        }
        picker = QuickPicker(title:L.text(options.isEmpty ? "No saved versions for this file" : "Local History…"),options:options,owner:window)
    }

    private func compareVersion(_ url:URL,doc:OpenDocument) throws {
        guard let window else { return }
        let data = try Data(contentsOf:url)
        let original = doc.buffer.text
        let snapshot = try? DocumentBuffer(data:data,url:url)
        let alert = ThemedAlert()
        alert.messageText = doc.displayName
        alert.informativeText = L.text("Saved version on the left. Current text on the right. Restore places the version in the editor.")
        if let snapshot {
            let stack = NSStackView(frame:NSRect(x:0,y:0,width:700,height:330))
            stack.distribution = .fillEqually
            for source in [snapshot.text,original] {
                let scroll = NSTextView.scrollableTextView()
                if let view = scroll.documentView as? NSTextView {
                    view.isEditable = false; view.font = .monospacedSystemFont(ofSize:12,weight:.regular); view.string = source
                }
                stack.addArrangedSubview(scroll)
            }
            alert.accessoryView = stack
        } else { alert.informativeText = L.text("Save a copy of the original bytes.") }
        alert.addButton(withTitle:L.text("Cancel"))
        alert.addButton(withTitle:L.text("Save As…"))
        if snapshot != nil && doc.previewURL == nil { alert.addButton(withTitle:L.text("Restore")) }
        alert.beginSheetModal(for:window) { [weak self,weak doc] result in
            guard let self,let doc else { return }
            if result == .alertSecondButtonReturn {
                let panel = Theme.savePanel(); panel.nameFieldStringValue = doc.displayName
                if panel.runModal() == .OK,let dest = panel.url {
                    do { try data.write(to:dest,options:.atomic) } catch { self.show(error) }
                }
            } else if result == .alertThirdButtonReturn,let snapshot,let pane = self.activePane,
                      pane.document === doc,doc.buffer.text == original,pane.textView.isEditable {
                pane.textView.restoreMultiEdit(snapshot.text,selections:[NSValue(range:NSRange(location:0,length:0))])
                pane.textView.undoManager?.setActionName(L.text("Local History…"))
            }
        }
    }
}
