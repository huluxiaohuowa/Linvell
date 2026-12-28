import AppKit
import SwiftUI

private enum DiffDisplayStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case unified = "unified"
    case sideBySide = "sideBySide"

    var id: String { rawValue }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .unified: return lang.t("统一视图", "Unified")
        case .sideBySide: return lang.t("左右分栏", "Side-by-Side")
        }
    }

    var icon: String {
        switch self {
        case .unified: return "text.alignleft"
        case .sideBySide: return "rectangle.split.2x1"
        }
    }
}

enum DiffActionMode: Equatable {
    case readOnly
    case unstaged
    case staged
}

struct DiffLineSelectionGroup: Identifiable, Sendable {
    let file: DiffFile
    let lineIDs: Set<Int>
    var id: String { file.id }
}

struct DiffView: View {
    let files: [DiffFile]
    var isLoading: Bool = false
    var headerTitle: String? = nil
    var mode: DiffActionMode = .readOnly
    var onStageHunk: ((DiffFile, DiffHunk) -> Void)? = nil
    var onUnstageHunk: ((DiffFile, DiffHunk) -> Void)? = nil
    var onDiscardHunk: ((DiffFile, DiffHunk) -> Void)? = nil
    var onStageLines: ((DiffFile, Set<Int>) -> Void)? = nil
    var onUnstageLines: ((DiffFile, Set<Int>) -> Void)? = nil
    var onDiscardLines: ((DiffFile, Set<Int>) -> Void)? = nil
    var onShowFileHistory: (() -> Void)? = nil
    var onShowBlame: (() -> Void)? = nil
    var imageSource: ImageDiffSource? = nil

    @AppStorage("gitx.diffDisplayStyle") private var diffStyleRaw: String = DiffDisplayStyle.unified.rawValue
    @AppStorage("gitx.imageDiffMode") private var imageDiffModeRaw: String = ImageDiffCompareMode.sideBySide.rawValue
    @State private var selectedGroups: [DiffLineSelectionGroup] = []
    @State private var clearSelectionToken: Int = 0
    @State private var loadedImagePayload: ImageDiffPayload? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private var diffStyle: DiffDisplayStyle {
        DiffDisplayStyle(rawValue: diffStyleRaw) ?? .unified
    }

    private var imageDiffMode: ImageDiffCompareMode {
        ImageDiffCompareMode(rawValue: imageDiffModeRaw) ?? .sideBySide
    }

    private var imageDiffModeBinding: Binding<ImageDiffCompareMode> {
        Binding(
            get: { imageDiffMode },
            set: { imageDiffModeRaw = $0.rawValue }
        )
    }

    private var isImagePreviewMode: Bool {
        guard let imageSource,
              ImageDiffService.isSupportedImagePath(imageSource.newPath)
              || (imageSource.oldPath.map(ImageDiffService.isSupportedImagePath) ?? false) else {
            return false
        }
        return files.isEmpty || files.allSatisfy(\.isBinary)
    }

    private var isPureNonImageBinary: Bool {
        !isImagePreviewMode && !files.isEmpty && files.allSatisfy(\.isBinary)
    }

    private var diffStyleBinding: Binding<DiffDisplayStyle> {
        Binding(
            get: { diffStyle },
            set: { diffStyleRaw = $0.rawValue }
        )
    }

    private var selectedChangeCount: Int {
        selectedGroups.reduce(0) { $0 + $1.lineIDs.count }
    }

    private var canShowLineActionBar: Bool {
        guard selectedChangeCount > 0 else { return false }
        switch mode {
        case .readOnly:
            return false
        case .unstaged:
            return onStageLines != nil || onDiscardLines != nil
        case .staged:
            return onUnstageLines != nil
        }
    }

    private var totalAdditions: Int {
        files.reduce(0) { $0 + $1.additionsCount }
    }

    private var totalDeletions: Int {
        files.reduce(0) { $0 + $1.deletionsCount }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = headerTitle ?? files.first?.newPath {
                HStack(spacing: 10) {
                    Image(systemName: isImagePreviewMode ? "photo" : "doc.text")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()

                    if isImagePreviewMode {
                        if loadedImagePayload?.hasBothImages == true {
                            GlassPillSegmentedControl(
                                options: ImageDiffCompareMode.allCases,
                                selection: imageDiffModeBinding,
                                label: { $0.title(in: lang) },
                                icon: { $0.icon },
                                size: .compact
                            )
                            .fixedSize()
                            .help(lang.t("切换图片对比模式（并排 / 卷帘 / 叠加）", "Switch image diff mode (Side-by-Side / Swipe / Onion)"))
                        }
                    } else if !isPureNonImageBinary {
                        GlassPillSegmentedControl(
                            options: DiffDisplayStyle.allCases,
                            selection: diffStyleBinding,
                            label: { $0.title(in: lang) },
                            icon: { $0.icon },
                            size: .compact
                        )
                        .fixedSize()
                        .help(lang.t("切换统一视图与左右分栏对比", "Switch between unified and side-by-side diff"))
                    }

                    if let onShowFileHistory {
                        GlassCircleIconButton(
                            symbol: "clock.arrow.circlepath",
                            size: 24,
                            iconSize: 10.5,
                            help: lang.t("查看文件历史", "File History"),
                            action: onShowFileHistory
                        )
                    }
                    if let onShowBlame {
                        GlassCircleIconButton(
                            symbol: "text.alignleft",
                            size: 24,
                            iconSize: 10.5,
                            help: lang.t("逐行追溯 (Blame)", "Blame"),
                            action: onShowBlame
                        )
                    }
                    if totalAdditions > 0 {
                        Text("+\(totalAdditions)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: 0x10B981))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color(hex: 0x10B981).opacity(0.13), in: Capsule())
                    }
                    if totalDeletions > 0 {
                        Text("-\(totalDeletions)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: 0xEF4444))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color(hex: 0xEF4444).opacity(0.13), in: Capsule())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                GlassHairlineDivider()
            }

            if canShowLineActionBar && !isImagePreviewMode {
                lineSelectionActionBar
                GlassHairlineDivider()
            }

            if isLoading {
                ProgressView(lang.t("加载 Diff...", "Loading diff..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isImagePreviewMode, let imageSource {
                ImageDiffView(
                    source: imageSource,
                    compareMode: imageDiffMode,
                    onPayloadLoaded: { payload in
                        loadedImagePayload = payload
                    }
                )
            } else if isPureNonImageBinary {
                VStack(spacing: 8) {
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("二进制文件，暂不预览文本 Diff", "Binary file — text diff preview unavailable"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text(lang.t("没有可显示的文本差异", "No text diff to display"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if diffStyle == .sideBySide {
                NativeSideBySideDiffView(
                    files: files,
                    mode: mode,
                    isDark: scheme == .dark,
                    language: lang,
                    clearSelectionToken: clearSelectionToken,
                    onSelectionChanged: { groups in
                        DispatchQueue.main.async { selectedGroups = groups }
                    },
                    onStageHunk: onStageHunk,
                    onUnstageHunk: onUnstageHunk,
                    onDiscardHunk: onDiscardHunk,
                    onStageLines: onStageLines,
                    onUnstageLines: onUnstageLines,
                    onDiscardLines: onDiscardLines
                )
            } else {
                NativeDiffTableView(
                    files: files,
                    mode: mode,
                    isDark: scheme == .dark,
                    language: lang,
                    clearSelectionToken: clearSelectionToken,
                    onSelectionChanged: { groups in
                        DispatchQueue.main.async { selectedGroups = groups }
                    },
                    onStageHunk: onStageHunk,
                    onUnstageHunk: onUnstageHunk,
                    onDiscardHunk: onDiscardHunk,
                    onStageLines: onStageLines,
                    onUnstageLines: onUnstageLines,
                    onDiscardLines: onDiscardLines
                )
            }
        }
        .glassCard(cornerRadius: 16, padding: 0)
        .onChange(of: diffStyleRaw) { _, _ in
            selectedGroups = []
        }
        .onChange(of: mode) { _, _ in
            selectedGroups = []
        }
        .onChange(of: imageSource) { _, _ in
            loadedImagePayload = nil
        }
    }

    private var lineSelectionActionBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "selection.pin.in.out")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(hex: 0x3B82F6))
            Text(lang.t("已选 \(selectedChangeCount) 行变更", "\(selectedChangeCount) changed line(s) selected"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if mode == .unstaged {
                if let onDiscardLines {
                    Button {
                        dispatchGroups(onDiscardLines)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                            Text(lang.t("回滚选中行", "Discard Lines"))
                        }
                    }
                    .buttonStyle(GlassDestructiveButtonStyle(size: .compact))
                }
                if let onStageLines {
                    Button {
                        dispatchGroups(onStageLines)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text(lang.t("暂存选中行", "Stage Lines"))
                        }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0x10B981), size: .compact))
                }
            } else if mode == .staged {
                if let onUnstageLines {
                    Button {
                        dispatchGroups(onUnstageLines)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .bold))
                            Text(lang.t("取消暂存选中行", "Unstage Lines"))
                        }
                    }
                    .buttonStyle(GlassSecondaryButtonStyle(tint: Color(hex: 0xF59E0B), size: .compact))
                }
            }

            Button {
                clearSelectionToken += 1
                selectedGroups = []
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(GitXTheme.subtleFill(scheme: scheme), in: Circle())
            }
            .buttonStyle(.plain)
            .help(lang.t("清除选择", "Clear Selection"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6.5)
        .background(Color(hex: 0x3B82F6).opacity(scheme == .dark ? 0.11 : 0.06))
    }

    private func dispatchGroups(_ action: (DiffFile, Set<Int>) -> Void) {
        let groups = selectedGroups
        clearSelectionToken += 1
        selectedGroups = []
        for group in groups where !group.lineIDs.isEmpty {
            action(group.file, group.lineIDs)
        }
    }
}

// MARK: - Flattened Row Model

private enum DiffTableRow {
    case binaryNotice
    case truncationNotice
    case fileBanner(String)
    case hunkHeader(DiffFile, DiffHunk)
    case codeLine(DiffFile, DiffHunk, DiffLine)

    var height: CGFloat {
        switch self {
        case .binaryNotice: return 48
        case .truncationNotice: return 28
        case .fileBanner: return 26
        case .hunkHeader: return 34
        case .codeLine: return 22
        }
    }

    var copyText: String? {
        if case let .codeLine(_, _, line) = self {
            return line.content
        }
        return nil
    }
}

private enum SideBySideTableRow {
    case binaryNotice
    case truncationNotice
    case fileBanner(String)
    case hunkHeader(DiffFile, DiffHunk)
    case line(DiffFile, DiffHunk, SideBySideDiffRow)

    var height: CGFloat {
        switch self {
        case .binaryNotice: return 48
        case .truncationNotice: return 28
        case .fileBanner: return 26
        case .hunkHeader: return 34
        case .line: return 22
        }
    }

    var copyText: String? {
        if case let .line(_, _, row) = self {
            return row.right?.content ?? row.left?.content
        }
        return nil
    }

    var oldCopyText: String? {
        if case let .line(_, _, row) = self {
            return row.left?.content
        }
        return nil
    }
}

private struct DiffContextMenuSpec {
    let isSideBySide: Bool
    let hasOldCopyText: Bool
    let mode: DiffActionMode
    let groups: [DiffLineSelectionGroup]
    let totalChangeLines: Int
    let singleSplitRow: (file: DiffFile, deletionID: Int, additionID: Int)?
    let copyAction: () -> Void
    let copyOldAction: () -> Void
    let stageAction: (() -> Void)?
    let unstageAction: (() -> Void)?
    let discardAction: (() -> Void)?
    let stageDeletionOnly: (() -> Void)?
    let stageAdditionOnly: (() -> Void)?
    let unstageDeletionOnly: (() -> Void)?
    let unstageAdditionOnly: (() -> Void)?
    let discardDeletionOnly: (() -> Void)?
    let discardAdditionOnly: (() -> Void)?
}

private func computeDiffIdentity(
    files: [DiffFile],
    mode: DiffActionMode,
    isDark: Bool,
    language: AppLanguage
) -> String {
    var hasher = Hasher()
    hasher.combine(mode)
    hasher.combine(isDark)
    hasher.combine(language.rawValue)
    hasher.combine(files.count)
    for file in files {
        hasher.combine(file.id)
        hasher.combine(file.isBinary)
        hasher.combine(file.isTruncated)
        hasher.combine(file.hunks.count)
        for hunk in file.hunks {
            hasher.combine(hunk.header)
            hasher.combine(hunk.lines.count)
            if let first = hunk.lines.first {
                hasher.combine(first.kind)
                hasher.combine(first.content.hashValue)
            }
            if let last = hunk.lines.last {
                hasher.combine(last.kind)
                hasher.combine(last.content.hashValue)
            }
        }
    }
    return "\(hasher.finalize())"
}

private enum DiffRenderCache {
    static let maxDisplayLineLength = 1500
    static let monoFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
    static let monoBoldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
    static let lineNumberFont = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
    static let uiFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    static let charAdvance: CGFloat = {
        let sample = "MMMMMMMMMM" as NSString
        return sample.size(withAttributes: [.font: monoFont]).width / 10.0
    }()

    static let gutterWidth: CGFloat = 104 // 40 old + 6 + 40 new + 8 + 10 padding
    static let centerGutterWidth: CGFloat = 88 // 44 old + 44 new (fixed center gutter)
    static let sideCodePrefixWidth: CGFloat = 24 // prefix +/- + padding inside left/right code panes

    static func displayText(for content: String, language: AppLanguage = L10n.current) -> String {
        if content.count > maxDisplayLineLength {
            return String(content.prefix(maxDisplayLineLength)) + language.t(" … [行过长已截断]", " … [line truncated]")
        }
        return content
    }

    static func palette(isDark: Bool) -> DiffPalette {
        isDark ? .dark : .light
    }
}

private struct DiffPalette {
    let additionBG: NSColor
    let deletionBG: NSColor
    let additionHighlight: NSColor
    let deletionHighlight: NSColor
    let additionPrefix: NSColor
    let deletionPrefix: NSColor
    let hunkHeaderBG: NSColor
    let bannerBG: NSColor
    let emptySideBG: NSColor
    let gutterDivider: NSColor
    let lineNumberText: NSColor
    let codeText: NSColor
    let secondaryText: NSColor
    let warningText: NSColor

    static let light = DiffPalette(
        additionBG: NSColor(srgbRed: 0xDC/255, green: 0xFC/255, blue: 0xE7/255, alpha: 1.0),
        deletionBG: NSColor(srgbRed: 0xFE/255, green: 0xE2/255, blue: 0xE2/255, alpha: 1.0),
        additionHighlight: NSColor(srgbRed: 0x86/255, green: 0xEF/255, blue: 0xAC/255, alpha: 1.0),
        deletionHighlight: NSColor(srgbRed: 0xFC/255, green: 0xA5/255, blue: 0xA5/255, alpha: 1.0),
        additionPrefix: NSColor(srgbRed: 0x05/255, green: 0x96/255, blue: 0x69/255, alpha: 1.0),
        deletionPrefix: NSColor(srgbRed: 0xDC/255, green: 0x26/255, blue: 0x26/255, alpha: 1.0),
        hunkHeaderBG: NSColor.black.withAlphaComponent(0.04),
        bannerBG: NSColor.black.withAlphaComponent(0.025),
        emptySideBG: NSColor.black.withAlphaComponent(0.028),
        gutterDivider: NSColor.black.withAlphaComponent(0.06),
        lineNumberText: NSColor.tertiaryLabelColor,
        codeText: NSColor.labelColor,
        secondaryText: NSColor.secondaryLabelColor,
        warningText: NSColor(srgbRed: 0xD9/255, green: 0x77/255, blue: 0x06/255, alpha: 1.0)
    )

    static let dark = DiffPalette(
        additionBG: NSColor(srgbRed: 0x10/255, green: 0xB9/255, blue: 0x81/255, alpha: 0.16),
        deletionBG: NSColor(srgbRed: 0xEF/255, green: 0x44/255, blue: 0x44/255, alpha: 0.16),
        additionHighlight: NSColor(srgbRed: 0x10/255, green: 0xB9/255, blue: 0x81/255, alpha: 0.38),
        deletionHighlight: NSColor(srgbRed: 0xEF/255, green: 0x44/255, blue: 0x44/255, alpha: 0.38),
        additionPrefix: NSColor(srgbRed: 0x34/255, green: 0xD3/255, blue: 0x99/255, alpha: 1.0),
        deletionPrefix: NSColor(srgbRed: 0xF8/255, green: 0x71/255, blue: 0x71/255, alpha: 1.0),
        hunkHeaderBG: NSColor.white.withAlphaComponent(0.06),
        bannerBG: NSColor.white.withAlphaComponent(0.035),
        emptySideBG: NSColor.white.withAlphaComponent(0.03),
        gutterDivider: NSColor.white.withAlphaComponent(0.08),
        lineNumberText: NSColor.tertiaryLabelColor,
        codeText: NSColor.labelColor,
        secondaryText: NSColor.secondaryLabelColor,
        warningText: NSColor(srgbRed: 0xFB/255, green: 0xBF/255, blue: 0x24/255, alpha: 1.0)
    )
}

// MARK: - AppKit Virtualized NSTableView Wrapper

private struct NativeDiffTableView: NSViewRepresentable {
    let files: [DiffFile]
    let mode: DiffActionMode
    let isDark: Bool
    let language: AppLanguage
    let clearSelectionToken: Int
    var onSelectionChanged: (([DiffLineSelectionGroup]) -> Void)?
    var onStageHunk: ((DiffFile, DiffHunk) -> Void)?
    var onUnstageHunk: ((DiffFile, DiffHunk) -> Void)?
    var onDiscardHunk: ((DiffFile, DiffHunk) -> Void)?
    var onStageLines: ((DiffFile, Set<Int>) -> Void)?
    var onUnstageLines: ((DiffFile, Set<Int>) -> Void)?
    var onDiscardLines: ((DiffFile, Set<Int>) -> Void)?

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

        let tableView = DiffTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.usesAutomaticRowHeights = false
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .noColumnAutoresizing

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DiffColumn"))
        column.minWidth = WorkspaceLayoutMetrics.changesRightMinWidth
        column.width = 900
        tableView.addTableColumn(column)

        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.copyHandler = { [weak coordinator = context.coordinator] in
            coordinator?.copySelectedLines(from: tableView)
        }
        tableView.menuProvider = { [weak coordinator = context.coordinator] in
            coordinator?.buildContextMenuItems()
        }

        scrollView.documentView = tableView
        scrollView.contentView.postsFrameChangedNotifications = true

        context.coordinator.tableView = tableView
        context.coordinator.scrollView = scrollView
        context.coordinator.column = column
        context.coordinator.observeResize()

        updateCoordinatorData(context.coordinator, tableView: tableView)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectionChanged = onSelectionChanged
        coordinator.onStageHunk = onStageHunk
        coordinator.onUnstageHunk = onUnstageHunk
        coordinator.onDiscardHunk = onDiscardHunk
        coordinator.onStageLines = onStageLines
        coordinator.onUnstageLines = onUnstageLines
        coordinator.onDiscardLines = onDiscardLines

        if coordinator.lastClearToken != clearSelectionToken {
            coordinator.lastClearToken = clearSelectionToken
            coordinator.tableView?.deselectAll(nil)
        }

        let identity = computeDiffIdentity(files: files, mode: mode, isDark: isDark, language: language)
        if coordinator.lastIdentity != identity, let tableView = coordinator.tableView {
            updateCoordinatorData(coordinator, tableView: tableView)
        }
    }

    private func updateCoordinatorData(_ coordinator: Coordinator, tableView: NSTableView) {
        var flattened: [DiffTableRow] = []
        var maxChars = 0
        let showFileBanners = files.count > 1

        for file in files {
            if showFileBanners {
                flattened.append(.fileBanner(file.newPath))
            }
            if file.isBinary {
                flattened.append(.binaryNotice)
                continue
            }
            if file.isTruncated {
                flattened.append(.truncationNotice)
            }
            for hunk in file.hunks {
                flattened.append(.hunkHeader(file, hunk))
                for line in hunk.lines {
                    let len = min(line.content.count, DiffRenderCache.maxDisplayLineLength + 16)
                    if len > maxChars { maxChars = len }
                    flattened.append(.codeLine(file, hunk, line))
                }
            }
        }

        coordinator.rows = flattened
        coordinator.mode = mode
        coordinator.isDark = isDark
        coordinator.language = language
        coordinator.contentWidth = DiffRenderCache.gutterWidth + 24 + CGFloat(maxChars) * DiffRenderCache.charAdvance + 36
        coordinator.lastIdentity = computeDiffIdentity(files: files, mode: mode, isDark: isDark, language: language)
        coordinator.syncColumnWidth()
        tableView.deselectAll(nil)
        tableView.reloadData()
        coordinator.notifySelectionChanged()
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [DiffTableRow] = []
        var mode: DiffActionMode = .readOnly
        var isDark: Bool = false
        var language: AppLanguage = .zhHans
        var contentWidth: CGFloat = 600
        var lastIdentity: String = ""
        var lastClearToken: Int = 0

        var onSelectionChanged: (([DiffLineSelectionGroup]) -> Void)?
        var onStageHunk: ((DiffFile, DiffHunk) -> Void)?
        var onUnstageHunk: ((DiffFile, DiffHunk) -> Void)?
        var onDiscardHunk: ((DiffFile, DiffHunk) -> Void)?
        var onStageLines: ((DiffFile, Set<Int>) -> Void)?
        var onUnstageLines: ((DiffFile, Set<Int>) -> Void)?
        var onDiscardLines: ((DiffFile, Set<Int>) -> Void)?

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
            rows.count
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            rows[row].height
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .codeLine = rows[row] { return true }
            return false
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            notifySelectionChanged()
        }

        func selectedChangeGroups() -> [DiffLineSelectionGroup] {
            guard let tableView else { return [] }
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return [] }

            var orderedKeys: [String] = []
            var filesByID: [String: DiffFile] = [:]
            var idsByFile: [String: Set<Int>] = [:]

            for idx in selected {
                guard idx >= 0 && idx < rows.count else { continue }
                guard case let .codeLine(file, _, line) = rows[idx],
                      line.kind == .addition || line.kind == .deletion else { continue }
                if filesByID[file.id] == nil {
                    orderedKeys.append(file.id)
                    filesByID[file.id] = file
                }
                idsByFile[file.id, default: []].insert(line.id)
            }

            return orderedKeys.compactMap { key in
                guard let file = filesByID[key], let ids = idsByFile[key], !ids.isEmpty else { return nil }
                return DiffLineSelectionGroup(file: file, lineIDs: ids)
            }
        }

        func notifySelectionChanged() {
            let groups = selectedChangeGroups()
            onSelectionChanged?(groups)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let item = rows[row]
            let palette = DiffRenderCache.palette(isDark: isDark)

            switch item {
            case let .codeLine(_, _, line):
                let id = NSUserInterfaceItemIdentifier("DiffLineCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffLineCellView) ?? {
                    let v = DiffLineCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(line: line, palette: palette, language: language)
                return cell

            case let .hunkHeader(file, hunk):
                let id = NSUserInterfaceItemIdentifier("DiffHunkHeaderCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffHunkHeaderCellView) ?? {
                    let v = DiffHunkHeaderCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(
                    header: hunk.header,
                    mode: mode,
                    palette: palette,
                    language: language,
                    actionsAlignment: .trailing,
                    onStage: onStageHunk.map { fn in { fn(file, hunk) } },
                    onUnstage: onUnstageHunk.map { fn in { fn(file, hunk) } },
                    onDiscard: onDiscardHunk.map { fn in { fn(file, hunk) } }
                )
                return cell

            case let .fileBanner(path):
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(text: path, color: palette.secondaryText, background: palette.bannerBG, monospaced: true)
                return cell

            case .truncationNotice:
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(
                    text: language.t("文件差异过大，已自动截断预览以保证流畅滚动（完整补丁操作不受影响）", "Diff preview truncated for smooth scrolling (full patch operations unaffected)"),
                    color: palette.warningText,
                    background: palette.warningText.withAlphaComponent(0.08),
                    monospaced: false
                )
                return cell

            case .binaryNotice:
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(text: language.t("二进制文件，暂不预览文本 Diff", "Binary file — text diff preview unavailable"), color: palette.secondaryText, background: .clear, monospaced: false)
                return cell
            }
        }

        func copySelectedLines(from tableView: NSTableView) {
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return }
            let text = selected.compactMap { idx -> String? in
                guard idx >= 0 && idx < rows.count else { return nil }
                return rows[idx].copyText
            }.joined(separator: "\n")
            guard !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }

        func buildContextMenuItems() -> DiffContextMenuSpec? {
            guard let tableView, !tableView.selectedRowIndexes.isEmpty else { return nil }
            let groups = selectedChangeGroups()
            let totalChangeLines = groups.reduce(0) { $0 + $1.lineIDs.count }

            let dispatch: (([DiffLineSelectionGroup], (DiffFile, Set<Int>) -> Void) -> Void) = { [weak self] targetGroups, fn in
                self?.tableView?.deselectAll(nil)
                for group in targetGroups where !group.lineIDs.isEmpty {
                    fn(group.file, group.lineIDs)
                }
            }

            return DiffContextMenuSpec(
                isSideBySide: false,
                hasOldCopyText: false,
                mode: mode,
                groups: groups,
                totalChangeLines: totalChangeLines,
                singleSplitRow: nil,
                copyAction: { [weak self, weak tableView] in
                    guard let tableView else { return }
                    self?.copySelectedLines(from: tableView)
                },
                copyOldAction: {},
                stageAction: (mode == .unstaged && totalChangeLines > 0 && onStageLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onStageLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                unstageAction: (mode == .staged && totalChangeLines > 0 && onUnstageLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onUnstageLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                discardAction: (mode == .unstaged && totalChangeLines > 0 && onDiscardLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onDiscardLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                stageDeletionOnly: nil,
                stageAdditionOnly: nil,
                unstageDeletionOnly: nil,
                unstageAdditionOnly: nil,
                discardDeletionOnly: nil,
                discardAdditionOnly: nil
            )
        }
    }
}

// MARK: - Three-Pane Synchronized Side-by-Side Diff View

private struct NativeSideBySideDiffView: NSViewRepresentable {
    let files: [DiffFile]
    let mode: DiffActionMode
    let isDark: Bool
    let language: AppLanguage
    let clearSelectionToken: Int
    var onSelectionChanged: (([DiffLineSelectionGroup]) -> Void)?
    var onStageHunk: ((DiffFile, DiffHunk) -> Void)?
    var onUnstageHunk: ((DiffFile, DiffHunk) -> Void)?
    var onDiscardHunk: ((DiffFile, DiffHunk) -> Void)?
    var onStageLines: ((DiffFile, Set<Int>) -> Void)?
    var onUnstageLines: ((DiffFile, Set<Int>) -> Void)?
    var onDiscardLines: ((DiffFile, Set<Int>) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> SideBySideDiffContainerView {
        let container = SideBySideDiffContainerView()
        let coordinator = context.coordinator
        coordinator.container = container
        coordinator.attach(to: container)

        updateCoordinatorData(coordinator)
        return container
    }

    func updateNSView(_ nsView: SideBySideDiffContainerView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectionChanged = onSelectionChanged
        coordinator.onStageHunk = onStageHunk
        coordinator.onUnstageHunk = onUnstageHunk
        coordinator.onDiscardHunk = onDiscardHunk
        coordinator.onStageLines = onStageLines
        coordinator.onUnstageLines = onUnstageLines
        coordinator.onDiscardLines = onDiscardLines

        if coordinator.lastClearToken != clearSelectionToken {
            coordinator.lastClearToken = clearSelectionToken
            coordinator.deselectAll()
        }

        let palette = DiffRenderCache.palette(isDark: isDark)
        nsView.updateDividerColor(palette.gutterDivider)

        let identity = computeDiffIdentity(files: files, mode: mode, isDark: isDark, language: language)
        if coordinator.lastIdentity != identity {
            updateCoordinatorData(coordinator)
        }
    }

    private func updateCoordinatorData(_ coordinator: Coordinator) {
        var flattened: [SideBySideTableRow] = []
        var maxSideChars = 0
        let showFileBanners = files.count > 1

        for file in files {
            if showFileBanners {
                flattened.append(.fileBanner(file.newPath))
            }
            if file.isBinary {
                flattened.append(.binaryNotice)
                continue
            }
            if file.isTruncated {
                flattened.append(.truncationNotice)
            }
            for hunk in file.hunks {
                flattened.append(.hunkHeader(file, hunk))
                let paired = DiffParser.buildSideBySideRows(for: hunk)
                for row in paired {
                    let leftLen = row.left.map { min($0.content.count, DiffRenderCache.maxDisplayLineLength + 16) } ?? 0
                    let rightLen = row.right.map { min($0.content.count, DiffRenderCache.maxDisplayLineLength + 16) } ?? 0
                    maxSideChars = max(maxSideChars, max(leftLen, rightLen))
                    flattened.append(.line(file, hunk, row))
                }
            }
        }

        coordinator.rows = flattened
        coordinator.mode = mode
        coordinator.isDark = isDark
        coordinator.language = language
        coordinator.contentPaneWidth = DiffRenderCache.sideCodePrefixWidth + CGFloat(maxSideChars) * DiffRenderCache.charAdvance + 28
        coordinator.lastIdentity = computeDiffIdentity(files: files, mode: mode, isDark: isDark, language: language)
        coordinator.reloadAndResetScroll()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [SideBySideTableRow] = []
        var mode: DiffActionMode = .readOnly
        var isDark: Bool = false
        var language: AppLanguage = .zhHans
        var contentPaneWidth: CGFloat = 400
        var lastIdentity: String = ""
        var lastClearToken: Int = 0

        var onSelectionChanged: (([DiffLineSelectionGroup]) -> Void)?
        var onStageHunk: ((DiffFile, DiffHunk) -> Void)?
        var onUnstageHunk: ((DiffFile, DiffHunk) -> Void)?
        var onDiscardHunk: ((DiffFile, DiffHunk) -> Void)?
        var onStageLines: ((DiffFile, Set<Int>) -> Void)?
        var onUnstageLines: ((DiffFile, Set<Int>) -> Void)?
        var onDiscardLines: ((DiffFile, Set<Int>) -> Void)?

        weak var container: SideBySideDiffContainerView?
        private var boundsObservers: [NSObjectProtocol] = []
        private var isSyncingScroll = false
        private var isSyncingSelection = false

        deinit {
            for observer in boundsObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(to container: SideBySideDiffContainerView) {
            let tables = [container.leftTableView, container.gutterTableView, container.rightTableView]
            for table in tables {
                table.delegate = self
                table.dataSource = self
                table.copyHandler = { [weak self, weak table] in
                    guard let table else { return }
                    self?.copySelectedLines(from: table)
                }
                table.menuProvider = { [weak self, weak table] in
                    guard let table else { return nil }
                    return self?.buildContextMenuItems(sourceTable: table)
                }
            }

            container.onLayout = { [weak self] leftWidth, rightWidth in
                self?.syncColumnWidths(leftPaneWidth: leftWidth, rightPaneWidth: rightWidth)
            }

            let clipViews = [
                container.leftScrollView.contentView,
                container.gutterScrollView.contentView,
                container.rightScrollView.contentView
            ]
            for clipView in clipViews {
                clipView.postsBoundsChangedNotifications = true
                let observer = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clipView,
                    queue: .main
                ) { [weak self, weak clipView] _ in
                    guard let self, let clipView else { return }
                    self.handleBoundsChange(from: clipView)
                }
                boundsObservers.append(observer)
            }
        }

        private func syncColumnWidths(leftPaneWidth: CGFloat, rightPaneWidth: CGFloat) {
            guard let container else { return }
            let targetWidth = max(max(leftPaneWidth, rightPaneWidth), contentPaneWidth)
            if abs(container.leftColumn.width - targetWidth) > 0.5 {
                container.leftColumn.width = targetWidth
            }
            if abs(container.rightColumn.width - targetWidth) > 0.5 {
                container.rightColumn.width = targetWidth
            }
            if abs(container.gutterColumn.width - DiffRenderCache.centerGutterWidth) > 0.5 {
                container.gutterColumn.width = DiffRenderCache.centerGutterWidth
            }
        }

        func reloadAndResetScroll() {
            guard let container else { return }
            syncColumnWidths(
                leftPaneWidth: container.leftScrollView.bounds.width,
                rightPaneWidth: container.rightScrollView.bounds.width
            )
            isSyncingSelection = true
            container.leftTableView.deselectAll(nil)
            container.gutterTableView.deselectAll(nil)
            container.rightTableView.deselectAll(nil)
            isSyncingSelection = false

            container.leftTableView.reloadData()
            container.gutterTableView.reloadData()
            container.rightTableView.reloadData()

            isSyncingScroll = true
            for sv in [container.leftScrollView, container.gutterScrollView, container.rightScrollView] {
                sv.contentView.scroll(to: .zero)
                sv.reflectScrolledClipView(sv.contentView)
            }
            isSyncingScroll = false

            notifySelectionChanged()
        }

        func deselectAll() {
            guard let container else { return }
            isSyncingSelection = true
            container.leftTableView.deselectAll(nil)
            container.gutterTableView.deselectAll(nil)
            container.rightTableView.deselectAll(nil)
            isSyncingSelection = false
            notifySelectionChanged()
        }

        private func handleBoundsChange(from source: NSClipView) {
            guard !isSyncingScroll, let container else { return }
            isSyncingScroll = true
            defer { isSyncingScroll = false }

            let origin = source.bounds.origin
            let isLeft = (source === container.leftScrollView.contentView)
            let isRight = (source === container.rightScrollView.contentView)

            let targets: [(NSScrollView, Bool)] = [
                (container.leftScrollView, isRight),
                (container.gutterScrollView, false),
                (container.rightScrollView, isLeft)
            ]

            for (scrollView, syncX) in targets {
                let clip = scrollView.contentView
                if clip === source { continue }
                let docSize = scrollView.documentView?.bounds.size ?? .zero
                let maxY = max(0, docSize.height - clip.bounds.height)
                let newY = min(max(0, origin.y), maxY)
                let newX: CGFloat
                if syncX {
                    let maxX = max(0, docSize.width - clip.bounds.width)
                    newX = min(max(0, origin.x), maxX)
                } else {
                    newX = clip.bounds.origin.x
                }
                if abs(clip.bounds.origin.x - newX) > 0.25 || abs(clip.bounds.origin.y - newY) > 0.25 {
                    clip.scroll(to: NSPoint(x: newX, y: newY))
                    scrollView.reflectScrolledClipView(clip)
                }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            rows.count
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            rows[row].height
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .line = rows[row] { return true }
            return false
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection,
                  let source = notification.object as? NSTableView,
                  let container else { return }
            isSyncingSelection = true
            let indexes = source.selectedRowIndexes
            for table in [container.leftTableView, container.gutterTableView, container.rightTableView] where table !== source {
                if table.selectedRowIndexes != indexes {
                    table.selectRowIndexes(indexes, byExtendingSelection: false)
                }
            }
            isSyncingSelection = false
            notifySelectionChanged()
        }

        func selectedChangeGroups() -> [DiffLineSelectionGroup] {
            guard let tableView = container?.rightTableView else { return [] }
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return [] }

            var orderedKeys: [String] = []
            var filesByID: [String: DiffFile] = [:]
            var idsByFile: [String: Set<Int>] = [:]

            for idx in selected {
                guard idx >= 0 && idx < rows.count else { continue }
                guard case let .line(file, _, sbsRow) = rows[idx] else { continue }
                let changeIDs = sbsRow.selectableChangeLineIDs
                guard !changeIDs.isEmpty else { continue }
                if filesByID[file.id] == nil {
                    orderedKeys.append(file.id)
                    filesByID[file.id] = file
                }
                idsByFile[file.id, default: []].formUnion(changeIDs)
            }

            return orderedKeys.compactMap { key in
                guard let file = filesByID[key], let ids = idsByFile[key], !ids.isEmpty else { return nil }
                return DiffLineSelectionGroup(file: file, lineIDs: ids)
            }
        }

        func notifySelectionChanged() {
            onSelectionChanged?(selectedChangeGroups())
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let container else { return nil }
            let item = rows[row]
            let palette = DiffRenderCache.palette(isDark: isDark)
            let isLeft = (tableView === container.leftTableView)
            let isGutter = (tableView === container.gutterTableView)

            switch item {
            case let .line(_, _, sbsRow):
                if isGutter {
                    let id = NSUserInterfaceItemIdentifier("SBSGutterCell")
                    let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SideBySideGutterCellView) ?? {
                        let v = SideBySideGutterCellView()
                        v.identifier = id
                        return v
                    }()
                    cell.configure(row: sbsRow, palette: palette)
                    return cell
                } else {
                    let id = NSUserInterfaceItemIdentifier("SBSCodeCell")
                    let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SideBySideCodeCellView) ?? {
                        let v = SideBySideCodeCellView()
                        v.identifier = id
                        return v
                    }()
                    cell.configure(line: isLeft ? sbsRow.left : sbsRow.right, palette: palette, language: language)
                    return cell
                }

            case let .hunkHeader(file, hunk):
                let id = NSUserInterfaceItemIdentifier("SBSHunkHeaderCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffHunkHeaderCellView) ?? {
                    let v = DiffHunkHeaderCellView()
                    v.identifier = id
                    return v
                }()
                if isLeft {
                    cell.configure(
                        header: hunk.header,
                        mode: .readOnly,
                        palette: palette,
                        language: language,
                        actionsAlignment: .trailing,
                        onStage: nil,
                        onUnstage: nil,
                        onDiscard: nil
                    )
                } else if isGutter {
                    cell.configure(
                        header: "",
                        mode: .readOnly,
                        palette: palette,
                        language: language,
                        actionsAlignment: .trailing,
                        onStage: nil,
                        onUnstage: nil,
                        onDiscard: nil
                    )
                } else {
                    cell.configure(
                        header: "",
                        mode: mode,
                        palette: palette,
                        language: language,
                        actionsAlignment: .leading,
                        onStage: onStageHunk.map { fn in { fn(file, hunk) } },
                        onUnstage: onUnstageHunk.map { fn in { fn(file, hunk) } },
                        onDiscard: onDiscardHunk.map { fn in { fn(file, hunk) } }
                    )
                }
                return cell

            case let .fileBanner(path):
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                cell.configure(text: isLeft ? path : "", color: palette.secondaryText, background: palette.bannerBG, monospaced: true)
                return cell

            case .truncationNotice:
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                let text = isLeft
                    ? language.t("文件差异过大，已自动截断预览（完整补丁不受影响）", "Diff preview truncated (full patch unaffected)")
                    : ""
                cell.configure(text: text, color: palette.warningText, background: palette.warningText.withAlphaComponent(0.08), monospaced: false)
                return cell

            case .binaryNotice:
                let id = NSUserInterfaceItemIdentifier("DiffNoticeCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? DiffNoticeCellView) ?? {
                    let v = DiffNoticeCellView()
                    v.identifier = id
                    return v
                }()
                let text = isLeft ? language.t("二进制文件，暂不预览文本 Diff", "Binary file — text diff preview unavailable") : ""
                cell.configure(text: text, color: palette.secondaryText, background: .clear, monospaced: false)
                return cell
            }
        }

        func copySelectedLines(from tableView: NSTableView) {
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return }
            let isLeft = (tableView === container?.leftTableView)
            let text = selected.compactMap { idx -> String? in
                guard idx >= 0 && idx < rows.count else { return nil }
                return isLeft ? (rows[idx].oldCopyText ?? rows[idx].copyText) : rows[idx].copyText
            }.joined(separator: "\n")
            guard !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }

        func copyOldSelectedLines(from tableView: NSTableView) {
            let selected = tableView.selectedRowIndexes
            guard !selected.isEmpty else { return }
            let text = selected.compactMap { idx -> String? in
                guard idx >= 0 && idx < rows.count else { return nil }
                return rows[idx].oldCopyText
            }.joined(separator: "\n")
            guard !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }

        func buildContextMenuItems(sourceTable: NSTableView) -> DiffContextMenuSpec? {
            let selected = sourceTable.selectedRowIndexes
            guard !selected.isEmpty else { return nil }
            let groups = selectedChangeGroups()
            let totalChangeLines = groups.reduce(0) { $0 + $1.lineIDs.count }

            let hasOldCopyText = selected.contains { idx in
                idx >= 0 && idx < rows.count && rows[idx].oldCopyText != nil
            }

            var splitRow: (file: DiffFile, deletionID: Int, additionID: Int)? = nil
            if selected.count == 1, let idx = selected.first, idx >= 0 && idx < rows.count {
                if case let .line(file, _, sbsRow) = rows[idx],
                   let left = sbsRow.left, left.kind == .deletion,
                   let right = sbsRow.right, right.kind == .addition {
                    splitRow = (file: file, deletionID: left.id, additionID: right.id)
                }
            }

            let dispatch: (([DiffLineSelectionGroup], (DiffFile, Set<Int>) -> Void) -> Void) = { [weak self] targetGroups, fn in
                self?.deselectAll()
                for group in targetGroups where !group.lineIDs.isEmpty {
                    fn(group.file, group.lineIDs)
                }
            }

            return DiffContextMenuSpec(
                isSideBySide: true,
                hasOldCopyText: hasOldCopyText,
                mode: mode,
                groups: groups,
                totalChangeLines: totalChangeLines,
                singleSplitRow: splitRow,
                copyAction: { [weak self, weak sourceTable] in
                    guard let sourceTable else { return }
                    self?.copySelectedLines(from: sourceTable)
                },
                copyOldAction: { [weak self, weak sourceTable] in
                    guard let sourceTable else { return }
                    self?.copyOldSelectedLines(from: sourceTable)
                },
                stageAction: (mode == .unstaged && totalChangeLines > 0 && onStageLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onStageLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                unstageAction: (mode == .staged && totalChangeLines > 0 && onUnstageLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onUnstageLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                discardAction: (mode == .unstaged && totalChangeLines > 0 && onDiscardLines != nil)
                    ? { [weak self] in
                        guard let fn = self?.onDiscardLines else { return }
                        dispatch(groups, fn)
                    } : nil,
                stageDeletionOnly: (mode == .unstaged && onStageLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onStageLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.deletionID])
                    } : nil,
                stageAdditionOnly: (mode == .unstaged && onStageLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onStageLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.additionID])
                    } : nil,
                unstageDeletionOnly: (mode == .staged && onUnstageLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onUnstageLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.deletionID])
                    } : nil,
                unstageAdditionOnly: (mode == .staged && onUnstageLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onUnstageLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.additionID])
                    } : nil,
                discardDeletionOnly: (mode == .unstaged && onDiscardLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onDiscardLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.deletionID])
                    } : nil,
                discardAdditionOnly: (mode == .unstaged && onDiscardLines != nil && splitRow != nil)
                    ? { [weak self] in
                        guard let fn = self?.onDiscardLines, let splitRow else { return }
                        self?.deselectAll()
                        fn(splitRow.file, [splitRow.additionID])
                    } : nil
            )
        }
    }
}

/// Scroll view that hides its vertical scroller (and optionally its horizontal scroller)
/// while still keeping `hasVerticalScroller = true` so macOS delivers wheel/trackpad scroll events.
private final class SyncScrollView: NSScrollView {
    override func tile() {
        super.tile()
        hideVerticalScrollerAndExpandContent()
    }

    override func layout() {
        super.layout()
        hideVerticalScrollerAndExpandContent()
    }

    private func hideVerticalScrollerAndExpandContent() {
        if let vScroller = verticalScroller, !vScroller.isHidden {
            vScroller.isHidden = true
        }
        var clipFrame = contentView.frame
        if abs(clipFrame.width - bounds.width) > 0.5 || clipFrame.origin.x != 0 {
            clipFrame.origin.x = 0
            clipFrame.size.width = bounds.width
            contentView.frame = clipFrame
        }
        if scrollerStyle == .legacy, let hScroller = horizontalScroller, !hScroller.isHidden {
            if let vScroller = verticalScroller {
                let cornerFrame = NSRect(
                    x: vScroller.frame.minX,
                    y: hScroller.frame.minY,
                    width: vScroller.frame.width,
                    height: hScroller.frame.height
                )
                for subview in subviews where subview !== contentView && subview !== vScroller && subview !== hScroller {
                    if abs(subview.frame.minX - cornerFrame.minX) <= 2,
                       abs(subview.frame.minY - cornerFrame.minY) <= 2,
                       abs(subview.frame.width - cornerFrame.width) <= 2,
                       abs(subview.frame.height - cornerFrame.height) <= 2 {
                        subview.isHidden = true
                    }
                }
            }
            var hFrame = hScroller.frame
            if abs(hFrame.width - bounds.width) > 0.5 || hFrame.origin.x != 0 {
                hFrame.origin.x = 0
                hFrame.size.width = bounds.width
                hScroller.frame = hFrame
            }
        }
    }
}

private final class SideBySideDiffContainerView: NSView {
    let leftScrollView = SyncScrollView()
    let gutterScrollView = SyncScrollView()
    let rightScrollView = GlassCodeScrollView()

    let leftTableView = DiffTableView()
    let gutterTableView = DiffTableView()
    let rightTableView = DiffTableView()

    let leftColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SBSLeftColumn"))
    let gutterColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SBSGutterColumn"))
    let rightColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SBSRightColumn"))

    private let leftDivider = NSView()
    private let rightDivider = NSView()

    var onLayout: ((CGFloat, CGFloat) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        configureScrollView(leftScrollView, table: leftTableView, column: leftColumn, showHorizontalScroller: true)
        configureScrollView(gutterScrollView, table: gutterTableView, column: gutterColumn, showHorizontalScroller: false)
        configureScrollView(rightScrollView, table: rightTableView, column: rightColumn, showHorizontalScroller: true)

        gutterColumn.width = DiffRenderCache.centerGutterWidth
        gutterColumn.minWidth = DiffRenderCache.centerGutterWidth
        gutterColumn.maxWidth = DiffRenderCache.centerGutterWidth

        leftDivider.wantsLayer = true
        rightDivider.wantsLayer = true

        addSubview(leftScrollView)
        addSubview(leftDivider)
        addSubview(gutterScrollView)
        addSubview(rightDivider)
        addSubview(rightScrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureScrollView(
        _ scrollView: NSScrollView,
        table: DiffTableView,
        column: NSTableColumn,
        showHorizontalScroller: Bool
    ) {
        scrollView.wantsLayer = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = showHorizontalScroller
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false

        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.usesAutomaticRowHeights = false
        table.style = .plain
        table.columnAutoresizingStyle = .noColumnAutoresizing

        column.minWidth = 80
        column.width = 400
        table.addTableColumn(column)
        scrollView.documentView = table
    }

    func updateDividerColor(_ color: NSColor) {
        leftDivider.layer?.backgroundColor = color.cgColor
        rightDivider.layer?.backgroundColor = color.cgColor
    }

    override func layout() {
        super.layout()
        let totalW = bounds.width
        let totalH = bounds.height
        let gutterW = DiffRenderCache.centerGutterWidth
        let leftW = max(80, floor((totalW - gutterW - 2) / 2))
        let rightW = max(80, totalW - leftW - 1 - gutterW - 1)

        leftScrollView.frame = NSRect(x: 0, y: 0, width: leftW, height: totalH)
        leftDivider.frame = NSRect(x: leftW, y: 0, width: 1, height: totalH)
        gutterScrollView.frame = NSRect(x: leftW + 1, y: 0, width: gutterW, height: totalH)
        rightDivider.frame = NSRect(x: leftW + 1 + gutterW, y: 0, width: 1, height: totalH)
        rightScrollView.frame = NSRect(x: leftW + 1 + gutterW + 1, y: 0, width: rightW, height: totalH)

        // Keep center gutter bottom aligned with code panes when classic horizontal scrollbars are visible.
        let legacyBottomInset: CGFloat
        if rightScrollView.scrollerStyle == .legacy,
           let hScroller = rightScrollView.horizontalScroller, !hScroller.isHidden {
            legacyBottomInset = hScroller.frame.height
        } else {
            legacyBottomInset = 0
        }
        if abs(gutterScrollView.contentInsets.bottom - legacyBottomInset) > 0.5 {
            gutterScrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: legacyBottomInset, right: 0)
        }

        onLayout?(leftW, rightW)
    }
}

// MARK: - Custom NSTableView (⌘C & Context Menu)

private final class DiffTableView: NSTableView {
    var copyHandler: (() -> Void)?
    var menuProvider: (() -> DiffContextMenuSpec?)?

    @objc func copy(_ sender: Any?) {
        copyHandler?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) {
            return !selectedRowIndexes.isEmpty
        }
        return super.validateUserInterfaceItem(item)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0 && !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        guard let spec = menuProvider?() else { return nil }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let lang = L10n.current

        GlassContextMenuController.shared.showActions(
            at: NSEvent.mouseLocation, owner: window,
            scheme: dark ? .dark : .light, language: lang
        ) {
            if let stageAction = spec.stageAction {
                Button(action: stageAction) {
                    Label(
                        lang.t("暂存选中行 (\(spec.totalChangeLines))", "Stage Selected Lines (\(spec.totalChangeLines))"),
                        systemImage: "plus.circle"
                    )
                }
            }
            if let unstageAction = spec.unstageAction {
                Button(action: unstageAction) {
                    Label(
                        lang.t("取消暂存选中行 (\(spec.totalChangeLines))", "Unstage Selected Lines (\(spec.totalChangeLines))"),
                        systemImage: "minus.circle"
                    )
                }
            }
            if let discardAction = spec.discardAction {
                Button(role: .destructive, action: discardAction) {
                    Label(
                        lang.t("回滚选中行 (\(spec.totalChangeLines))", "Discard Selected Lines (\(spec.totalChangeLines))"),
                        systemImage: "arrow.uturn.backward"
                    )
                }
            }

            if spec.stageDeletionOnly != nil || spec.unstageDeletionOnly != nil || spec.discardDeletionOnly != nil {
                Divider()
                if let fn = spec.stageDeletionOnly {
                    Button(action: fn) {
                        Label(lang.t("仅暂存左侧删除行", "Stage Deletion Only"), systemImage: "minus.square")
                    }
                }
                if let fn = spec.stageAdditionOnly {
                    Button(action: fn) {
                        Label(lang.t("仅暂存右侧新增行", "Stage Addition Only"), systemImage: "plus.square")
                    }
                }
                if let fn = spec.unstageDeletionOnly {
                    Button(action: fn) {
                        Label(lang.t("仅取消暂存删除行", "Unstage Deletion Only"), systemImage: "minus.square")
                    }
                }
                if let fn = spec.unstageAdditionOnly {
                    Button(action: fn) {
                        Label(lang.t("仅取消暂存新增行", "Unstage Addition Only"), systemImage: "plus.square")
                    }
                }
                if let fn = spec.discardDeletionOnly {
                    Button(role: .destructive, action: fn) {
                        Label(lang.t("仅回滚左侧删除行", "Discard Deletion Only"), systemImage: "arrow.uturn.backward")
                    }
                }
                if let fn = spec.discardAdditionOnly {
                    Button(role: .destructive, action: fn) {
                        Label(lang.t("仅回滚右侧新增行", "Discard Addition Only"), systemImage: "arrow.uturn.backward")
                    }
                }
            }

            if spec.stageAction != nil || spec.unstageAction != nil || spec.discardAction != nil {
                Divider()
            }

            Button(action: spec.copyAction) {
                HStack {
                    Label(lang.t("复制选中行", "Copy Selected Lines"), systemImage: "doc.on.doc")
                    Spacer()
                    Text("⌘C").foregroundStyle(.secondary)
                }
            }
            if spec.hasOldCopyText {
                Button(action: spec.copyOldAction) {
                    Label(lang.t("复制旧版选中行", "Copy Old Selected Lines"), systemImage: "doc.on.clipboard")
                }
            }
        }
        return nil
    }
}

// MARK: - Inline Highlight Helper

private func drawDiffCodeText(
    _ displayString: String,
    line: DiffLine,
    at origin: NSPoint,
    palette: DiffPalette
) {
    if line.highlightRanges.isEmpty {
        (displayString as NSString).draw(
            at: origin,
            withAttributes: [
                .font: DiffRenderCache.monoFont,
                .foregroundColor: palette.codeText
            ]
        )
    } else {
        let attr = NSMutableAttributedString(
            string: displayString,
            attributes: [
                .font: DiffRenderCache.monoFont,
                .foregroundColor: palette.codeText
            ]
        )
        let hlColor = line.kind == .addition ? palette.additionHighlight : palette.deletionHighlight
        let totalLen = attr.length
        let chars = Array(displayString)
        for range in line.highlightRanges {
            let lower = max(0, min(range.lowerBound, chars.count))
            let upper = max(lower, min(range.upperBound, chars.count))
            guard lower < upper else { continue }
            let nsRange = NSRange(
                displayString.index(displayString.startIndex, offsetBy: lower)..<displayString.index(displayString.startIndex, offsetBy: upper),
                in: displayString
            )
            if NSMaxRange(nsRange) <= totalLen {
                attr.addAttribute(.backgroundColor, value: hlColor, range: nsRange)
            }
        }
        attr.draw(at: origin)
    }
}

// MARK: - Direct-Draw DiffLineCellView (Zero Subview Overhead)

private final class DiffLineCellView: NSTableCellView {
    private var line: DiffLine?
    private var palette: DiffPalette = .light
    private var displayString: String = ""

    override var isFlipped: Bool { true }

    func configure(line: DiffLine, palette: DiffPalette, language: AppLanguage) {
        self.line = line
        self.palette = palette
        self.displayString = DiffRenderCache.displayText(for: line.content, language: language)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let line else { return }

        // Background tint
        switch line.kind {
        case .addition:
            palette.additionBG.setFill()
            bounds.fill()
        case .deletion:
            palette.deletionBG.setFill()
            bounds.fill()
        case .context, .meta:
            break
        }

        // Subtle gutter divider line
        palette.gutterDivider.setFill()
        NSRect(x: DiffRenderCache.gutterWidth - 10, y: 0, width: 1, height: bounds.height).fill()

        let yText: CGFloat = 3.5

        // Old & New line numbers (right-aligned in gutter)
        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: DiffRenderCache.lineNumberFont,
            .foregroundColor: palette.lineNumberText
        ]
        if let oldNum = line.oldLineNumber {
            let s = String(oldNum) as NSString
            let w = s.size(withAttributes: numAttrs).width
            s.draw(at: NSPoint(x: max(4, 42 - w), y: yText + 0.5), withAttributes: numAttrs)
        }
        if let newNum = line.newLineNumber {
            let s = String(newNum) as NSString
            let w = s.size(withAttributes: numAttrs).width
            s.draw(at: NSPoint(x: max(46, 86 - w), y: yText + 0.5), withAttributes: numAttrs)
        }

        // Prefix (+/-)
        let prefixChar: String
        let prefixColor: NSColor
        switch line.kind {
        case .addition:
            prefixChar = "+"
            prefixColor = palette.additionPrefix
        case .deletion:
            prefixChar = "-"
            prefixColor = palette.deletionPrefix
        case .context, .meta:
            prefixChar = " "
            prefixColor = palette.secondaryText
        }
        (prefixChar as NSString).draw(
            at: NSPoint(x: DiffRenderCache.gutterWidth - 2, y: yText),
            withAttributes: [
                .font: DiffRenderCache.monoBoldFont,
                .foregroundColor: prefixColor
            ]
        )

        let codeOrigin = NSPoint(x: DiffRenderCache.gutterWidth + 12, y: yText)
        drawDiffCodeText(displayString, line: line, at: codeOrigin, palette: palette)
    }
}

// MARK: - Direct-Draw SideBySideCodeCellView & SideBySideGutterCellView

private final class SideBySideCodeCellView: NSTableCellView {
    private var line: DiffLine?
    private var palette: DiffPalette = .light
    private var displayString: String = ""

    override var isFlipped: Bool { true }

    func configure(line: DiffLine?, palette: DiffPalette, language: AppLanguage) {
        self.line = line
        self.palette = palette
        self.displayString = line.map { DiffRenderCache.displayText(for: $0.content, language: language) } ?? ""
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let line else {
            palette.emptySideBG.setFill()
            bounds.fill()
            return
        }

        switch line.kind {
        case .addition:
            palette.additionBG.setFill()
            bounds.fill()
        case .deletion:
            palette.deletionBG.setFill()
            bounds.fill()
        case .context, .meta:
            break
        }

        let yText: CGFloat = 3.5
        let prefixChar: String
        let prefixColor: NSColor
        switch line.kind {
        case .addition:
            prefixChar = "+"
            prefixColor = palette.additionPrefix
        case .deletion:
            prefixChar = "-"
            prefixColor = palette.deletionPrefix
        case .context, .meta:
            prefixChar = " "
            prefixColor = palette.secondaryText
        }
        (prefixChar as NSString).draw(
            at: NSPoint(x: 6, y: yText),
            withAttributes: [
                .font: DiffRenderCache.monoBoldFont,
                .foregroundColor: prefixColor
            ]
        )

        drawDiffCodeText(displayString, line: line, at: NSPoint(x: DiffRenderCache.sideCodePrefixWidth, y: yText), palette: palette)
    }
}

private final class SideBySideGutterCellView: NSTableCellView {
    private var row: SideBySideDiffRow?
    private var palette: DiffPalette = .light

    override var isFlipped: Bool { true }

    func configure(row: SideBySideDiffRow, palette: DiffPalette) {
        self.row = row
        self.palette = palette
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        let midX = floor(bounds.width / 2.0)
        let leftRect = NSRect(x: 0, y: 0, width: midX, height: bounds.height)
        let rightRect = NSRect(x: midX + 1, y: 0, width: max(0, bounds.width - midX - 1), height: bounds.height)

        let yText: CGFloat = 4.0
        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: DiffRenderCache.lineNumberFont,
            .foregroundColor: palette.lineNumberText
        ]

        // Left half (old line number)
        if let left = row.left {
            switch left.kind {
            case .deletion:
                palette.deletionBG.setFill()
                leftRect.fill()
            case .addition:
                palette.additionBG.setFill()
                leftRect.fill()
            case .context, .meta:
                break
            }
            if let oldNum = left.oldLineNumber {
                let s = String(oldNum) as NSString
                let w = s.size(withAttributes: numAttrs).width
                s.draw(at: NSPoint(x: max(4, midX - w - 6), y: yText), withAttributes: numAttrs)
            }
        } else {
            palette.emptySideBG.setFill()
            leftRect.fill()
        }

        // Center divider
        palette.gutterDivider.setFill()
        NSRect(x: midX, y: 0, width: 1, height: bounds.height).fill()

        // Right half (new line number)
        if let right = row.right {
            switch right.kind {
            case .addition:
                palette.additionBG.setFill()
                rightRect.fill()
            case .deletion:
                palette.deletionBG.setFill()
                rightRect.fill()
            case .context, .meta:
                break
            }
            if let newNum = right.newLineNumber {
                let s = String(newNum) as NSString
                let w = s.size(withAttributes: numAttrs).width
                s.draw(at: NSPoint(x: rightRect.origin.x + max(4, rightRect.width - w - 6), y: yText), withAttributes: numAttrs)
            }
        } else {
            palette.emptySideBG.setFill()
            rightRect.fill()
        }
    }
}

// MARK: - Hunk Header Cell View

private final class DiffHunkHeaderCellView: NSTableCellView {
    enum ActionsAlignment {
        case trailing
        case leading
    }

    private let headerLabel = NSTextField(labelWithString: "")
    private let discardButton = NSButton(title: "", target: nil, action: nil)
    private let stageButton = NSButton(title: "", target: nil, action: nil)
    private let unstageButton = NSButton(title: "", target: nil, action: nil)
    private let stack: NSStackView
    private let separator = NSBox()

    private var trailingStackConstraint: NSLayoutConstraint!
    private var leadingStackConstraint: NSLayoutConstraint!
    private var labelTrailingToStackConstraint: NSLayoutConstraint!
    private var labelTrailingToEdgeConstraint: NSLayoutConstraint!

    private var onStage: (() -> Void)?
    private var onUnstage: (() -> Void)?
    private var onDiscard: (() -> Void)?

    override init(frame frameRect: NSRect) {
        stack = NSStackView(views: [discardButton, stageButton, unstageButton])
        super.init(frame: frameRect)
        wantsLayer = true

        headerLabel.font = DiffRenderCache.monoBoldFont
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLabel)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        stack.orientation = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        configureButton(discardButton, tint: NSColor(srgbRed: 0xEF/255, green: 0x44/255, blue: 0x44/255, alpha: 1.0), action: #selector(handleDiscard))
        configureButton(stageButton, tint: NSColor(srgbRed: 0x05/255, green: 0x96/255, blue: 0x69/255, alpha: 1.0), action: #selector(handleStage))
        configureButton(unstageButton, tint: NSColor(srgbRed: 0xD9/255, green: 0x77/255, blue: 0x06/255, alpha: 1.0), action: #selector(handleUnstage))

        trailingStackConstraint = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        leadingStackConstraint = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        labelTrailingToStackConstraint = headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: stack.leadingAnchor, constant: -10)
        labelTrailingToEdgeConstraint = headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            headerLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            labelTrailingToStackConstraint,

            trailingStackConstraint,
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureButton(_ btn: NSButton, tint: NSColor, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 12
        btn.layer?.backgroundColor = tint.withAlphaComponent(0.13).cgColor
        btn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        btn.contentTintColor = tint
        btn.target = self
        btn.action = action
        btn.attributedTitle = NSAttributedString(
            string: "  \(btn.title)  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: tint
            ]
        )
        btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    private func applyButtonTitle(_ btn: NSButton, title: String, tint: NSColor) {
        btn.attributedTitle = NSAttributedString(
            string: "  \(title)  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: tint
            ]
        )
    }

    func configure(
        header: String,
        mode: DiffActionMode,
        palette: DiffPalette,
        language: AppLanguage,
        actionsAlignment: ActionsAlignment = .trailing,
        onStage: (() -> Void)?,
        onUnstage: (() -> Void)?,
        onDiscard: (() -> Void)?
    ) {
        layer?.backgroundColor = palette.hunkHeaderBG.cgColor
        headerLabel.stringValue = header
        headerLabel.textColor = palette.secondaryText
        headerLabel.isHidden = header.isEmpty

        if actionsAlignment == .leading {
            trailingStackConstraint.isActive = false
            labelTrailingToStackConstraint.isActive = false
            leadingStackConstraint.isActive = true
            labelTrailingToEdgeConstraint.isActive = true
        } else {
            leadingStackConstraint.isActive = false
            labelTrailingToEdgeConstraint.isActive = false
            trailingStackConstraint.isActive = true
            labelTrailingToStackConstraint.isActive = true
        }

        applyButtonTitle(discardButton, title: language.t("回滚区块", "Discard Hunk"), tint: NSColor(srgbRed: 0xEF/255, green: 0x44/255, blue: 0x44/255, alpha: 1.0))
        applyButtonTitle(stageButton, title: language.t("暂存区块", "Stage Hunk"), tint: NSColor(srgbRed: 0x05/255, green: 0x96/255, blue: 0x69/255, alpha: 1.0))
        applyButtonTitle(unstageButton, title: language.t("取消暂存区块", "Unstage Hunk"), tint: NSColor(srgbRed: 0xD9/255, green: 0x77/255, blue: 0x06/255, alpha: 1.0))

        self.onStage = onStage
        self.onUnstage = onUnstage
        self.onDiscard = onDiscard

        discardButton.isHidden = !(mode == .unstaged && onDiscard != nil)
        stageButton.isHidden = !(mode == .unstaged && onStage != nil)
        unstageButton.isHidden = !(mode == .staged && onUnstage != nil)
    }

    @objc private func handleStage() { onStage?() }
    @objc private func handleUnstage() { onUnstage?() }
    @objc private func handleDiscard() { onDiscard?() }
}

// MARK: - Notice / File Banner Cell View

private final class DiffNoticeCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, color: NSColor, background: NSColor, monospaced: Bool) {
        layer?.backgroundColor = background.cgColor
        label.stringValue = text
        label.textColor = color
        label.font = monospaced ? DiffRenderCache.monoBoldFont : DiffRenderCache.uiFont
    }
}
