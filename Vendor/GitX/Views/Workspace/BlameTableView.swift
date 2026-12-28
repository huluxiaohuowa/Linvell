import AppKit
import SwiftUI

struct BlameTableView: NSViewRepresentable {
    let lines: [GitBlameLine]
    let selectedLineNumber: Int?
    let highlightedCommitHash: String?
    let searchQuery: String
    let scrollToLineNumber: Int?
    let scrollRequestToken: Int
    let isDark: Bool
    let accentColor: NSColor
    let language: AppLanguage
    var onSelectLine: (GitBlameLine) -> Void
    var onNavigateCommit: (String) -> Void
    var onBlamePrevious: (GitBlameLine) -> Void
    var onCopyHash: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = GlassCodeScrollView()
        scrollView.wantsLayer = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let tableView = BlameNSTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.usesAutomaticRowHeights = false
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .noColumnAutoresizing

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("BlameColumn"))
        column.minWidth = 560
        column.width = 980
        tableView.addTableColumn(column)

        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.copyHandler = { [weak coordinator = context.coordinator] in
            coordinator?.copyLine(at: tableView.selectedRow)
        }
        tableView.presentMenu = { [weak coordinator = context.coordinator] row, point in
            coordinator?.showContextMenu(for: row, at: point)
        }

        scrollView.documentView = tableView
        scrollView.contentView.postsFrameChangedNotifications = true

        context.coordinator.tableView = tableView
        context.coordinator.scrollView = scrollView
        context.coordinator.column = column
        context.coordinator.observeResize()

        applyState(to: context.coordinator, tableView: tableView, reloadAll: true)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectLine = onSelectLine
        coordinator.onNavigateCommit = onNavigateCommit
        coordinator.onBlamePrevious = onBlamePrevious
        coordinator.onCopyHash = onCopyHash

        guard let tableView = coordinator.tableView else { return }

        let dataIdentity = computeDataIdentity()
        let visualIdentity = computeVisualIdentity()

        if coordinator.lastDataIdentity != dataIdentity {
            applyState(to: coordinator, tableView: tableView, reloadAll: true)
        } else if coordinator.lastVisualIdentity != visualIdentity {
            applyState(to: coordinator, tableView: tableView, reloadAll: false)
        }

        if let targetLine = scrollToLineNumber, coordinator.lastScrollToken != scrollRequestToken {
            coordinator.lastScrollToken = scrollRequestToken
            let targetIndex = lines.firstIndex { $0.finalLineNumber == targetLine } ?? max(0, targetLine - 1)
            if targetIndex >= 0 && targetIndex < lines.count {
                tableView.scrollRowToVisible(targetIndex)
                let visibleCenterOffset = max(0, (nsView.contentView.bounds.height - BlameMetrics.rowHeight) / 2)
                let desiredY = max(0, CGFloat(targetIndex) * BlameMetrics.rowHeight - visibleCenterOffset)
                let maxY = max(0, tableView.bounds.height - nsView.contentView.bounds.height)
                nsView.contentView.scroll(to: NSPoint(x: nsView.contentView.bounds.origin.x, y: min(desiredY, maxY)))
                nsView.reflectScrolledClipView(nsView.contentView)
            }
        }
    }

    private func computeDataIdentity() -> Int {
        var hasher = Hasher()
        hasher.combine(lines.count)
        if let first = lines.first {
            hasher.combine(first.commitHash)
            hasher.combine(first.finalLineNumber)
            hasher.combine(first.content)
        }
        if let last = lines.last {
            hasher.combine(last.commitHash)
            hasher.combine(last.finalLineNumber)
            hasher.combine(last.content)
        }
        hasher.combine(language.rawValue)
        return hasher.finalize()
    }

    private func computeVisualIdentity() -> Int {
        var hasher = Hasher()
        hasher.combine(selectedLineNumber)
        hasher.combine(highlightedCommitHash)
        hasher.combine(searchQuery)
        hasher.combine(isDark)
        hasher.combine(accentColor)
        return hasher.finalize()
    }

    private func applyState(to coordinator: Coordinator, tableView: NSTableView, reloadAll: Bool) {
        coordinator.lines = lines
        coordinator.selectedLineNumber = selectedLineNumber
        coordinator.highlightedCommitHash = highlightedCommitHash
        coordinator.searchQuery = searchQuery
        coordinator.isDark = isDark
        coordinator.accentColor = accentColor
        coordinator.language = language
        coordinator.onSelectLine = onSelectLine
        coordinator.onNavigateCommit = onNavigateCommit
        coordinator.onBlamePrevious = onBlamePrevious
        coordinator.onCopyHash = onCopyHash

        if reloadAll {
            let maxChars = lines.reduce(60) { max($0, min($1.content.count, BlameMetrics.maxDisplayLineLength + 16)) }
            coordinator.contentWidth = BlameMetrics.codeStartX + CGFloat(maxChars) * BlameMetrics.charAdvance + 40
            coordinator.lastDataIdentity = computeDataIdentity()
            coordinator.lastVisualIdentity = computeVisualIdentity()
            coordinator.syncColumnWidth()
            tableView.reloadData()
        } else {
            coordinator.lastVisualIdentity = computeVisualIdentity()
            let visible = tableView.rows(in: tableView.visibleRect)
            if visible.length > 0 {
                let idxs = IndexSet(integersIn: visible.location..<(visible.location + visible.length))
                tableView.reloadData(forRowIndexes: idxs, columnIndexes: IndexSet(integer: 0))
            } else {
                tableView.reloadData()
            }
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var lines: [GitBlameLine] = []
        var selectedLineNumber: Int?
        var highlightedCommitHash: String?
        var searchQuery: String = ""
        var isDark: Bool = false
        var accentColor: NSColor = .systemBlue
        var language: AppLanguage = .zhHans
        var contentWidth: CGFloat = 900
        var lastDataIdentity: Int = 0
        var lastVisualIdentity: Int = 0
        var lastScrollToken: Int = -1

        var onSelectLine: ((GitBlameLine) -> Void)?
        var onNavigateCommit: ((String) -> Void)?
        var onBlamePrevious: ((GitBlameLine) -> Void)?
        var onCopyHash: ((String) -> Void)?

        weak var tableView: NSTableView?
        weak var scrollView: NSScrollView?
        weak var column: NSTableColumn?
        private var resizeObserver: NSObjectProtocol?

        deinit {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
            }
        }

        func observeResize() {
            guard let clipView = scrollView?.contentView else { return }
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                self?.syncColumnWidth()
            }
        }

        func syncColumnWidth() {
            guard let clipWidth = scrollView?.contentView.bounds.width, let column else { return }
            let target = max(clipWidth, contentWidth)
            if abs(column.width - target) > 0.5 {
                column.width = target
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            lines.count
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            BlameMetrics.rowHeight
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("BlameLineCell")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? BlameLineCellView)
                ?? {
                    let v = BlameLineCellView()
                    v.identifier = identifier
                    return v
                }()
            let line = lines[row]
            cell.configure(
                line: line,
                isSelected: selectedLineNumber == line.finalLineNumber,
                isCommitHighlighted: highlightedCommitHash != nil && highlightedCommitHash == line.commitHash,
                searchQuery: searchQuery,
                isDark: isDark,
                accentColor: accentColor,
                language: language
            )
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let tableView else { return }
            let row = tableView.selectedRow
            guard row >= 0 && row < lines.count else { return }
            onSelectLine?(lines[row])
        }

        func copyLine(at row: Int) {
            guard row >= 0 && row < lines.count else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines[row].content, forType: .string)
        }

        @MainActor
        func showContextMenu(for row: Int, at point: NSPoint) {
            guard lines.indices.contains(row) else { return }
            let line = lines[row]
            GlassContextMenuController.shared.showActions(
                at: point, owner: tableView?.window,
                scheme: isDark ? .dark : .light, language: language
            ) {
                Button(language.t("复制代码行", "Copy Code Line"), systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line.content, forType: .string)
                }
                if !line.isUncommitted {
                    Button(language.t("复制 Commit Hash (\(line.shortHash))", "Copy Commit Hash (\(line.shortHash))"),
                           systemImage: "number") { [weak self] in self?.onCopyHash?(line.commitHash) }
                    Divider()
                    Button(language.t("在提交历史中定位", "Show in Commit History"), systemImage: "clock.arrow.circlepath") {
                        [weak self] in self?.onNavigateCommit?(line.commitHash)
                    }
                    if line.previousCommitHash != nil {
                        Button(language.t("追溯前一次修改 (Blame Previous)", "Blame Previous Revision"),
                               systemImage: "arrow.uturn.backward") { [weak self] in self?.onBlamePrevious?(line) }
                    }
                }
            }
        }
    }
}

private enum BlameMetrics {
    static let rowHeight: CGFloat = 22
    static let heatWidth: CGFloat = 3
    static let metaEndX: CGFloat = 238
    static let lineNumEndX: CGFloat = 286
    static let codeStartX: CGFloat = 296
    static let maxDisplayLineLength = 1500

    static let monoFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
    static let hashFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
    static let authorFont = NSFont.systemFont(ofSize: 11.0, weight: .medium)
    static let dateFont = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .regular)
    static let lineNumberFont = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
    static let charAdvance: CGFloat = {
        let sample = "MMMMMMMMMM" as NSString
        return sample.size(withAttributes: [.font: monoFont]).width / 10.0
    }()

    static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()
}

private final class BlameNSTableView: NSTableView {
    var copyHandler: (() -> Void)?
    var presentMenu: ((Int, NSPoint) -> Void)?

    @objc func copy(_ sender: Any?) {
        copyHandler?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) {
            return selectedRow >= 0
        }
        return super.validateUserInterfaceItem(item)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0 else { return nil }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        presentMenu?(row, NSEvent.mouseLocation)
        return nil
    }
}

private final class BlameLineCellView: NSTableCellView {
    private var line: GitBlameLine?
    private var isSelected: Bool = false
    private var isCommitHighlighted: Bool = false
    private var searchQuery: String = ""
    private var isDark: Bool = false
    private var accentColor: NSColor = .systemBlue
    private var language: AppLanguage = .zhHans

    override var isFlipped: Bool { true }

    func configure(
        line: GitBlameLine,
        isSelected: Bool,
        isCommitHighlighted: Bool,
        searchQuery: String,
        isDark: Bool,
        accentColor: NSColor,
        language: AppLanguage
    ) {
        self.line = line
        self.isSelected = isSelected
        self.isCommitHighlighted = isCommitHighlighted
        self.searchQuery = searchQuery
        self.isDark = isDark
        self.accentColor = accentColor
        self.language = language
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let line else { return }

        // Row background highlight
        if isSelected {
            accentColor.withAlphaComponent(isDark ? 0.24 : 0.14).setFill()
            bounds.fill()
        } else if isCommitHighlighted {
            accentColor.withAlphaComponent(isDark ? 0.12 : 0.075).setFill()
            bounds.fill()
        } else if line.isUncommitted {
            NSColor(srgbRed: 0xF5/255, green: 0x9E/255, blue: 0x0B/255, alpha: isDark ? 0.09 : 0.06).setFill()
            bounds.fill()
        }

        // Metadata lane subtle tint
        let metaBG = isDark ? NSColor.white.withAlphaComponent(0.018) : NSColor.black.withAlphaComponent(0.014)
        metaBG.setFill()
        NSRect(x: BlameMetrics.heatWidth, y: 0, width: BlameMetrics.metaEndX - BlameMetrics.heatWidth, height: bounds.height).fill()

        // Heat bar (age indicator)
        let heatColor: NSColor = line.isUncommitted
            ? NSColor(srgbRed: 0xF5/255, green: 0x9E/255, blue: 0x0B/255, alpha: 0.92)
            : accentColor.withAlphaComponent(0.14 + CGFloat(line.ageRank) * 0.71)
        heatColor.setFill()
        NSRect(x: 0, y: 0, width: BlameMetrics.heatWidth, height: bounds.height).fill()

        // Block separator
        if line.isBlockStart && line.finalLineNumber > 1 {
            let sepColor = isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.07)
            sepColor.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        }

        // Vertical dividers
        let dividerColor = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.065)
        dividerColor.setFill()
        NSRect(x: BlameMetrics.metaEndX, y: 0, width: 1, height: bounds.height).fill()
        NSRect(x: BlameMetrics.lineNumEndX, y: 0, width: 1, height: bounds.height).fill()

        // Commit metadata on first line of each contiguous blame block
        if line.isBlockStart {
            let hashColor = line.isUncommitted
                ? NSColor(srgbRed: 0xD9/255, green: 0x77/255, blue: 0x06/255, alpha: 1.0)
                : (isDark ? accentColor.blended(withFraction: 0.25, of: .white) ?? accentColor : accentColor)
            let hashAttrs: [NSAttributedString.Key: Any] = [
                .font: BlameMetrics.hashFont,
                .foregroundColor: hashColor
            ]
            let hashStr = line.shortHash as NSString
            let hashSize = hashStr.size(withAttributes: hashAttrs)
            let hashY = (bounds.height - hashSize.height) / 2
            hashStr.draw(at: NSPoint(x: 8, y: hashY), withAttributes: hashAttrs)

            let dateText = line.isUncommitted ? "" : BlameMetrics.dateFormatter.string(from: line.authorDate)
            let dateAttrs: [NSAttributedString.Key: Any] = [
                .font: BlameMetrics.dateFont,
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
            let dateStr = dateText as NSString
            let dateWidth = dateText.isEmpty ? 0 : dateStr.size(withAttributes: dateAttrs).width
            if !dateText.isEmpty {
                let dSize = dateStr.size(withAttributes: dateAttrs)
                dateStr.draw(
                    at: NSPoint(x: BlameMetrics.metaEndX - 8 - dSize.width, y: (bounds.height - dSize.height) / 2),
                    withAttributes: dateAttrs
                )
            }

            let authorX: CGFloat = 64
            let authorMaxW = max(20, BlameMetrics.metaEndX - 8 - dateWidth - 8 - authorX)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let authorAttrs: [NSAttributedString.Key: Any] = [
                .font: BlameMetrics.authorFont,
                .foregroundColor: line.isUncommitted ? NSColor.systemOrange : NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
            let authorStr = line.authorName as NSString
            let aHeight = authorStr.size(withAttributes: [.font: BlameMetrics.authorFont]).height
            authorStr.draw(
                in: NSRect(x: authorX, y: (bounds.height - aHeight) / 2, width: authorMaxW, height: aHeight + 2),
                withAttributes: authorAttrs
            )
        }

        // Line number
        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: BlameMetrics.lineNumberFont,
            .foregroundColor: isSelected ? NSColor.labelColor : NSColor.tertiaryLabelColor
        ]
        let numStr = "\(line.finalLineNumber)" as NSString
        let numSize = numStr.size(withAttributes: numAttrs)
        numStr.draw(
            at: NSPoint(x: BlameMetrics.lineNumEndX - 8 - numSize.width, y: (bounds.height - numSize.height) / 2),
            withAttributes: numAttrs
        )

        // Code content with optional search highlighting
        let displayText: String
        if line.content.count > BlameMetrics.maxDisplayLineLength {
            displayText = String(line.content.prefix(BlameMetrics.maxDisplayLineLength)) + language.t(" … [行过长已截断]", " … [line truncated]")
        } else {
            displayText = line.content
        }

        let attrString = NSMutableAttributedString(
            string: displayText,
            attributes: [
                .font: BlameMetrics.monoFont,
                .foregroundColor: NSColor.labelColor
            ]
        )

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            let nsText = displayText as NSString
            var searchRange = NSRange(location: 0, length: nsText.length)
            let highlightBG = NSColor(srgbRed: 0xF5/255, green: 0x9E/255, blue: 0x0B/255, alpha: isDark ? 0.36 : 0.30)
            while searchRange.location < nsText.length {
                let found = nsText.range(of: trimmedQuery, options: [.caseInsensitive], range: searchRange)
                if found.location == NSNotFound { break }
                attrString.addAttribute(.backgroundColor, value: highlightBG, range: found)
                let nextLoc = found.location + max(1, found.length)
                searchRange = NSRange(location: nextLoc, length: nsText.length - nextLoc)
            }
        }

        let textY = (bounds.height - BlameMetrics.monoFont.capHeight) / 2 - 3
        attrString.draw(at: NSPoint(x: BlameMetrics.codeStartX, y: max(0, textY)))
    }
}
