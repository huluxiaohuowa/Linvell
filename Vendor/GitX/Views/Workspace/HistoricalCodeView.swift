import AppKit
import SwiftUI

struct HistoricalCodeView: View {
    let content: HistoricalFileContent?
    var isLoading: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Group {
            if isLoading {
                ProgressView(lang.t("正在加载文件内容...", "Loading file content..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let content {
                if content.isBinary {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.zipper")
                            .font(.system(size: 32))
                            .foregroundStyle(.tertiary)
                        Text(lang.t("二进制文件，无法直接预览文本", "Binary file cannot be previewed as text"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(ByteCountFormatter.string(fromByteCount: Int64(content.byteSize), countStyle: .file))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(lang.t("可使用上方「导出...」保存到本地查看", "Use Export above to save this version locally"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if content.lines.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc")
                            .font(.system(size: 26))
                            .foregroundStyle(.tertiary)
                        Text(lang.t("文件内容为空", "File is empty"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        if content.isTruncated {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                Text(lang.t("文件过大，仅预览前 1.5 MB 内容（可点击导出查看完整文件）", "File is large; previewing the first 1.5 MB only (export for the full file)"))
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(Color(hex: 0xD97706))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(hex: 0xF59E0B).opacity(scheme == .dark ? 0.16 : 0.11))
                            GlassHairlineDivider()
                        }

                        NativeCodeTableView(
                            lines: content.lines,
                            contentIdentity: "\(content.commitHash):\(content.filePath):\(content.byteSize):\(content.isTruncated)",
                            isDark: scheme == .dark,
                            language: lang
                        )
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("选择一个文件以预览历史源码", "Select a file to preview historical source"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private enum CodeRenderMetrics {
    static let maxDisplayLineLength = 2000
    static let rowHeight: CGFloat = 21
    static let gutterWidth: CGFloat = 52
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
    static let lineNumberFont = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
    static let charAdvance: CGFloat = {
        let sample = "MMMMMMMMMM" as NSString
        return sample.size(withAttributes: [.font: monoFont]).width / 10.0
    }()
}

private struct NativeCodeTableView: NSViewRepresentable {
    let lines: [String]
    let contentIdentity: String
    let isDark: Bool
    let language: AppLanguage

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

        let tableView = CopyableCodeTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.usesAutomaticRowHeights = false
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .noColumnAutoresizing

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CodeColumn"))
        column.minWidth = 320
        column.width = 800
        tableView.addTableColumn(column)

        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.copyHandler = { [weak coordinator = context.coordinator] in
            coordinator?.copySelectedLines(from: tableView)
        }

        scrollView.documentView = tableView
        scrollView.contentView.postsFrameChangedNotifications = true

        context.coordinator.tableView = tableView
        context.coordinator.scrollView = scrollView
        context.coordinator.column = column
        context.coordinator.observeResize()
        updateData(context.coordinator, tableView: tableView)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let identity = "\(contentIdentity)|\(isDark)|\(language.rawValue)|\(lines.count)"
        if coordinator.lastIdentity != identity, let tableView = coordinator.tableView {
            updateData(coordinator, tableView: tableView)
        }
    }

    private func updateData(_ coordinator: Coordinator, tableView: NSTableView) {
        coordinator.lines = lines
        coordinator.isDark = isDark
        coordinator.language = language
        let maxChars = lines.reduce(60) { max($0, min($1.count, CodeRenderMetrics.maxDisplayLineLength + 16)) }
        coordinator.contentWidth = CodeRenderMetrics.gutterWidth + 16 + CGFloat(maxChars) * CodeRenderMetrics.charAdvance + 36
        coordinator.lastIdentity = "\(contentIdentity)|\(isDark)|\(language.rawValue)|\(lines.count)"
        coordinator.syncColumnWidth()
        tableView.reloadData()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var lines: [String] = []
        var isDark: Bool = false
        var language: AppLanguage = .zhHans
        var contentWidth: CGFloat = 600
        var lastIdentity: String = ""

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
            CodeRenderMetrics.rowHeight
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("HistoricalCodeCell")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? HistoricalCodeCellView)
                ?? {
                    let v = HistoricalCodeCellView()
                    v.identifier = identifier
                    return v
                }()
            cell.configure(
                lineNumber: row + 1,
                text: lines[row],
                isDark: isDark,
                language: language
            )
            return cell
        }

        func copySelectedLines(from tableView: NSTableView) {
            let selected = tableView.selectedRowIndexes
            let indices = selected.isEmpty ? IndexSet(integersIn: 0..<lines.count) : selected
            let joined = indices.compactMap { idx -> String? in
                guard idx >= 0 && idx < lines.count else { return nil }
                return lines[idx]
            }.joined(separator: "\n")
            guard !joined.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
        }
    }
}

private final class CopyableCodeTableView: NSTableView {
    var copyHandler: (() -> Void)?

    @objc func copy(_ sender: Any?) {
        copyHandler?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) {
            return numberOfRows > 0
        }
        return super.validateUserInterfaceItem(item)
    }
}

private final class HistoricalCodeCellView: NSTableCellView {
    private var lineNumber: Int = 1
    private var text: String = ""
    private var isDark: Bool = false
    private var language: AppLanguage = .zhHans

    override var isFlipped: Bool { true }

    func configure(lineNumber: Int, text: String, isDark: Bool, language: AppLanguage) {
        self.lineNumber = lineNumber
        self.text = text
        self.isDark = isDark
        self.language = language
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let gutterWidth = CodeRenderMetrics.gutterWidth
        let dividerColor = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.06)
        let gutterBG = isDark ? NSColor.white.withAlphaComponent(0.02) : NSColor.black.withAlphaComponent(0.015)

        gutterBG.setFill()
        NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height).fill()

        dividerColor.setFill()
        NSRect(x: gutterWidth, y: 0, width: 1, height: bounds.height).fill()

        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: CodeRenderMetrics.lineNumberFont,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let numStr = "\(lineNumber)" as NSString
        let numSize = numStr.size(withAttributes: numAttrs)
        numStr.draw(
            at: NSPoint(x: gutterWidth - 8 - numSize.width, y: (bounds.height - numSize.height) / 2),
            withAttributes: numAttrs
        )

        let displayText: String
        if text.count > CodeRenderMetrics.maxDisplayLineLength {
            displayText = String(text.prefix(CodeRenderMetrics.maxDisplayLineLength)) + language.t(" … [行过长已截断]", " … [line truncated]")
        } else {
            displayText = text
        }

        let codeAttrs: [NSAttributedString.Key: Any] = [
            .font: CodeRenderMetrics.monoFont,
            .foregroundColor: NSColor.labelColor
        ]
        let codeStr = displayText as NSString
        let textY = (bounds.height - codeStr.size(withAttributes: codeAttrs).height) / 2
        codeStr.draw(at: NSPoint(x: gutterWidth + 12, y: max(0, textY)), withAttributes: codeAttrs)
    }
}
