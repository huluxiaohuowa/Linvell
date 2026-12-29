import AppKit

extension WorkspaceController {
    func tabMenu(for document: OpenDocument) -> NSMenu {
        let menu = NSMenu()
        for (title,action) in [
            (pinnedTabs.contains(document.buffer.id) ? "Unpin Tab" : "Pin Tab",#selector(pinTab(_:))),
            ("Wrap Tabs",#selector(toggleWrapping)),
            ("Search Open Tabs",#selector(searchTabs)),
            ("Move Tab Left",#selector(moveTabLeft(_:))),
            ("Move Tab Right",#selector(moveTabRight(_:))),
            ("Close Other Tabs",#selector(closeOtherTabs(_:))),
            ("Close Tab",#selector(closeSelectedTab(_:)))
        ] {
            let item = NSMenuItem(title:L.text(title),action:action,keyEquivalent:"")
            if action == #selector(toggleWrapping) { item.state = wrapping ? .on : .off }
            item.target = self
            item.representedObject = document.buffer.id
            menu.addItem(item)
        }
        if let path = document.remote?.path ?? document.fileURL?.path {
            menu.addItem(.separator())
            let project = document.remote == nil ? root?.url.path : remoteDirectory
            for item in ExplorerActions.pathItems(path,relative:ExplorerActions.relative(path,under:project),reveal:document.remote == nil ? document.fileURL : nil) { menu.addItem(item) }
        }
        return menu
    }

    @objc func selectNextTab() { selectTab(offset:1) }
    @objc func selectPreviousTab() { selectTab(offset:-1) }

    private func selectTab(offset: Int) {
        guard !documents.isEmpty else { return }
        guard let index = documents.firstIndex(where:{ $0 === current }) else {
            activate(offset > 0 ? documents[0] : documents[documents.count-1]); return
        }
        let next = (index+offset+documents.count)%documents.count
        if next != index { activate(documents[next]) }
    }

    func moveTab(_ id: UUID,by offset: Int) {
        guard let index = documents.firstIndex(where:{ $0.buffer.id == id }),
              documents.indices.contains(index+offset) else { return }
        _ = moveTab(id,toInsertion:index+offset+(offset > 0 ? 1 : 0))
    }

    @discardableResult
    func moveTab(_ id: UUID,toInsertion boundary: Int) -> Bool {
        guard let source = documents.firstIndex(where:{ $0.buffer.id == id }),
              (0...documents.count).contains(boundary) else { return false }
        let proposed = boundary > source ? boundary-1 : boundary
        let destination = pinnedTabs.contains(id) ? min(proposed,pinnedTabs.count-1) : max(proposed,pinnedTabs.count)
        guard source != destination else { return true }
        let document = documents.remove(at:source)
        documents.insert(document,at:destination)
        renderTabs()
        persistWorkspaceTabs()
        return true
    }
    @objc private func moveTabLeft(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { moveTab(id,by:-1) }
    }
    @objc private func moveTabRight(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { moveTab(id,by:1) }
    }
    @objc private func closeOtherTabs(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        for document in documents.reversed() where document.buffer.id != id && !pinnedTabs.contains(document.buffer.id) {
            closeDocument(document)
            if documents.contains(where:{ $0 === document }) { break }
        }
    }
    @objc private func closeSelectedTab(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID,
              let document = documents.first(where:{ $0.buffer.id == id }) else { return }
        closeDocument(document)
    }
}

extension WorkspaceController {
    func sortPinned() {
        documents = documents.filter { pinnedTabs.contains($0.buffer.id) } + documents.filter { !pinnedTabs.contains($0.buffer.id) }
    }
    @objc func pinTab(_ item:NSMenuItem) {
        guard let id = item.representedObject as? UUID,let doc = documents.first(where:{ $0.buffer.id == id }) else { return }
        if !pinnedTabs.insert(id).inserted { pinnedTabs.remove(id) }
        if let row = tabRows[id] {
            row.menu = tabMenu(for:doc); row.arrangedSubviews[1].menu = row.menu
        }
        sortPinned(); renderTabs(); persistWorkspaceTabs()
    }
    @objc func toggleWrapping() {
        wrapping.toggle(); UserDefaults.standard.set(wrapping,forKey:"wrapEditorTabs")
        for row in orderedRows { row.menu?.items.first(where:{ $0.action == #selector(toggleWrapping) })?.state = wrapping ? .on : .off }
        renderTabs()
    }
    func layoutTabs() {
        let rows = orderedRows
        var lines = [[NSStackView]()]
        let limit = max(140,tabScroll.contentSize.width-12)
        var width:CGFloat = 0
        for row in rows {
            let size = row.fittingSize.width + 5
            if wrapping && width > 0 && width+size > limit && lines.count < 3 { lines.append([]); width = 0 }
            lines[lines.count-1].append(row); width += size
        }
        let multi = lines.count > 1
        if !multi && tabs.orientation == .horizontal && tabs.arrangedSubviews.elementsEqual(rows,by:{ $0 === $1 }) { return }
        tabs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        tabs.orientation = multi ? .vertical : .horizontal
        tabs.alignment = multi ? .leading : .centerY; tabs.spacing = multi ? 4 : 5
        for line in lines {
            let container = multi ? NSStackView() : tabs
            if multi { container.orientation = .horizontal; container.alignment = .centerY; container.spacing = 5; tabs.addArrangedSubview(container) }
            for row in line { row.removeFromSuperview(); container.addArrangedSubview(row) }
        }
        sizeStrip(lines.count)
    }
}
