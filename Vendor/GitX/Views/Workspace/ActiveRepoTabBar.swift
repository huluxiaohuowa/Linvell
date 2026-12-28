import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum TabDragPayload {
    private static let prefix = "gitx-tab:"

    static func encode(sessionId: UUID, repoId: UUID) -> String {
        "\(prefix)\(sessionId.uuidString):\(repoId.uuidString)"
    }

    static func decode(_ raw: String) -> (sourceSessionId: UUID?, repoId: UUID)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(prefix) {
            let body = String(trimmed.dropFirst(prefix.count))
            let parts = body.split(separator: ":").map(String.init)
            if parts.count == 2, let sourceId = UUID(uuidString: parts[0]), let repoId = UUID(uuidString: parts[1]) {
                return (sourceId, repoId)
            }
            return nil
        }
        if let repoId = UUID(uuidString: trimmed) {
            return (nil, repoId)
        }
        return nil
    }
}

struct ActiveRepoTabBar: View {
    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    @State private var dropTargetTabId: UUID?
    @State private var isDropTargetedEnd = false
    @State private var isScrollingTabs = false

    private var openRepos: [SavedRepository] {
        let lookup = Dictionary(store.repositories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return session.openTabRepoIds.compactMap { lookup[$0] }
    }

    private var isCustomDragAppendingAtEnd: Bool {
        guard let drag = store.activeTabDrag,
              drag.hoveredTargetSessionId == session.id,
              drag.hoveredInsertBeforeRepoId == nil,
              !drag.willTearOffToNewWindow else {
            return false
        }
        // Only highlight trailing bar when dragging from another window or moving an existing tab
        return true
    }

    var body: some View {
        let repos = openRepos
        HStack(spacing: 8) {
            GeometryReader { scrollGeo in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            HStack(spacing: 5) {
                                ForEach(repos) { repo in
                                    let isCustomInsertBefore =
                                        store.activeTabDrag?.hoveredTargetSessionId == session.id &&
                                        store.activeTabDrag?.hoveredInsertBeforeRepoId == repo.id &&
                                        store.activeTabDrag?.willTearOffToNewWindow == false &&
                                        store.activeTabDrag?.repoId != repo.id

                                    ActiveRepoTabChip(
                                        repo: repo,
                                        summary: store.statusSummaries[repo.id],
                                        isActive: session.selectedDestination == .repository(repo.id),
                                        isPinned: session.pinnedTabRepoIds.contains(repo.id),
                                        isScrolling: isScrollingTabs,
                                        isDropBeforeTarget: dropTargetTabId == repo.id || isCustomInsertBefore,
                                        onTearOff: { repoId, screenPoint in
                                            if let newId = store.detachTabToNewWindow(repoId, from: session.id, screenPoint: screenPoint) {
                                                store.presentWindow(newId)
                                            }
                                        }
                                    )
                                    .id(repo.id)
                                }

                                // Trailing indicator marker when appending at the end
                                Color.clear
                                    .frame(width: 12, height: 28)
                                    .overlay(alignment: .leading) {
                                        if isDropTargetedEnd || isCustomDragAppendingAtEnd {
                                            Capsule()
                                                .fill(Color(hex: 0x3B82F6))
                                                .frame(width: 2.5, height: 18)
                                                .padding(.leading, 2)
                                        }
                                    }
                            }
                            .padding(.vertical, 2)
                            .background(TabBarHoverLockOverlay())


                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 36, maxHeight: 36)
                        }
                        .frame(minWidth: max(0, scrollGeo.size.width), minHeight: 36, alignment: .leading)
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                    .onScrollPhaseChange { _, newPhase in
                        let scrolling = (newPhase != .idle)
                        if isScrollingTabs != scrolling {
                            isScrollingTabs = scrolling
                        }
                    }
                    .onChange(of: session.selectedDestination) { _, newDest in
                        if case let .repository(id) = newDest {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                proxy.scrollTo(id)
                            }
                        }
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: TabBarDropDelegate(
                            onTargetChange: { targeted in
                                if targeted {
                                    let beforeId = TabDragCoordinator.shared.insertBeforeRepoId(
                                        in: session.id,
                                        at: NSEvent.mouseLocation,
                                        excluding: nil
                                    )
                                    if dropTargetTabId != beforeId {
                                        dropTargetTabId = beforeId
                                    }
                                    isDropTargetedEnd = (beforeId == nil)
                                } else {
                                    dropTargetTabId = nil
                                    isDropTargetedEnd = false
                                }
                            },
                            onUpdate: {
                                let beforeId = TabDragCoordinator.shared.insertBeforeRepoId(
                                    in: session.id,
                                    at: NSEvent.mouseLocation,
                                    excluding: nil
                                )
                                if dropTargetTabId != beforeId {
                                    dropTargetTabId = beforeId
                                }
                                let atEnd = (beforeId == nil)
                                if isDropTargetedEnd != atEnd {
                                    isDropTargetedEnd = atEnd
                                }
                            },
                            onPerformTransfer: { sourceSessionId, repoId in
                                let beforeId = TabDragCoordinator.shared.insertBeforeRepoId(
                                    in: session.id,
                                    at: NSEvent.mouseLocation,
                                    excluding: repoId
                                )
                                dropTargetTabId = nil
                                isDropTargetedEnd = false
                                DispatchQueue.main.async {
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                        store.transferTab(repoId, from: sourceSessionId, to: session.id, before: beforeId)
                                    }
                                }
                            }
                        )
                    )
                }
            }
            .frame(height: 36)

            if repos.count >= 2 {
                PreviousRepoSwitchPill(
                    previousRepo: previousRepository(in: store.repositories),
                    onSwitch: {
                        store.switchToPreviousRepository(in: session)
                    }
                )
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .frame(height: 48)
        .background {
            ZStack {
                Rectangle()
                    .fill(GitXTheme.cardSurface(scheme: scheme).opacity(scheme == .dark ? 0.55 : 0.6))

            }
            .overlay(alignment: .bottom) {
                let highlighted = isDropTargetedEnd || (store.activeTabDrag?.hoveredTargetSessionId == session.id && store.activeTabDrag?.sourceSessionId != session.id)
                Rectangle()
                    .fill(highlighted ? Color(hex: 0x3B82F6).opacity(0.75) : GitXTheme.cardBorder(scheme: scheme))
                    .frame(height: highlighted ? 2 : 1)
            }
        }
    }
    private func previousRepository(in repositories: [SavedRepository]) -> SavedRepository? {
        let validLookup = Dictionary(repositories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentId: UUID?
        if case let .repository(id) = session.selectedDestination {
            currentId = id
        } else {
            currentId = nil
        }
        guard let prevId = session.recentRepoIds.first(where: { $0 != currentId && validLookup[$0] != nil }) else {
            return nil
        }
        return validLookup[prevId]
    }
}

private struct PreviousRepoSwitchPill: View {
    let previousRepo: SavedRepository?
    let onSwitch: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isHovered = false

    var body: some View {
        let accent = previousRepo.map { GitXTheme.accentColor(for: $0.accentIndex) } ?? Color(hex: 0x3B82F6)
        Button(action: onSwitch) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered ? accent : .secondary)

                if let previousRepo {
                    RepoAvatarBadge(
                        name: previousRepo.name,
                        accentIndex: previousRepo.accentIndex,
                        size: 16,
                        cornerRadius: 4.5,
                        showShadow: false,
                        imagePath: store.iconPath(for: previousRepo)
                    )
                    Text(previousRepo.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.82))
                        .lineLimit(1)
                        .frame(maxWidth: 148, alignment: .leading)
                }

                Text("⌃Tab")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isHovered ? Color.primary.opacity(0.8) : Color.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(GitXTheme.subtleFill(scheme: scheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 0.8)
                    }
            }
            .padding(.leading, 9)
            .padding(.trailing, 7)
            .frame(height: 30)
            .background {
                Capsule(style: .continuous)
                    .fill(isHovered ? (scheme == .dark ? Color.white.opacity(0.12) : Color.white) : GitXTheme.cardSurface(scheme: scheme))
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? (isHovered ? 0.28 : 0.16) : (isHovered ? 0.08 : 0.04)),
                        radius: isHovered ? 6 : 3,
                        x: 0,
                        y: isHovered ? 2 : 1
                    )
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(isHovered ? accent.opacity(0.45) : GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(lang.t("在最近两个项目间快速切换 (⌃Tab)", "Switch between the two most recent repositories (⌃Tab)"))
        .fixedSize(horizontal: true, vertical: false)
        .onHover { isHovered = $0 }
    }
}

private struct ActiveRepoTabChip: View {
    let repo: SavedRepository
    let summary: RepositoryStatusSummary?
    let isActive: Bool
    let isPinned: Bool
    let isScrolling: Bool
    let isDropBeforeTarget: Bool
    let onTearOff: (UUID, NSPoint) -> Void

    @Environment(AppStore.self) private var store
    @Environment(WindowSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isHovered = false

    private var accent: Color {
        GitXTheme.accentColor(for: repo.accentIndex)
    }

    private var effectiveHovered: Bool {
        isHovered && !isScrolling
    }

    private var showCloseButton: Bool {
        !isPinned && (effectiveHovered || isActive)
    }

    private var isBeingDragged: Bool {
        store.activeTabDrag?.sourceSessionId == session.id && store.activeTabDrag?.repoId == repo.id
    }

    var body: some View {
        HStack(spacing: 0) {
            // Draggable & clickable label area (padding lives inside so the entire pill surface intercepts mouseDown)
            HStack(spacing: 6) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accent)
                }

                RepoAvatarBadge(name: repo.name, accentIndex: repo.accentIndex, size: 18, cornerRadius: 5, showShadow: false, imagePath: store.iconPath(for: repo))

                if repo.isLinkedWorktree {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x0EA5E9))
                        .help(lang.t("关联工作树", "Linked Worktree"))
                }

                Text(repo.name)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(1)

                if let summary, !summary.isMissing {
                    if summary.aheadCount > 0 {
                        Text("↑\(summary.aheadCount)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(hex: 0x3B82F6))
                    }
                    if summary.totalDirtyCount > 0 {
                        Text("\(summary.totalDirtyCount)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Color(hex: 0xF06A4E), in: Capsule())
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, isPinned ? 10 : 5)
            .padding(.vertical, 6.5)
            .contentShape(Rectangle())
            .overlay {
                TabDragSourceOverlay(
                    sessionId: session.id,
                    repoId: repo.id,
                    previewTitle: repo.name,
                    accentColor: accent,
                    store: store,
                    onTap: {
                        store.openRepository(repo.id, in: session)
                    },
                    onTearOff: onTearOff
                )
            }

            if !isPinned {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        store.closeTab(repo.id, in: session)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(GitXTheme.subtleFill(scheme: scheme), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 7)
                .opacity(showCloseButton ? 1 : 0)
                .allowsHitTesting(showCloseButton)
                .help(lang.t("关闭标签 (⌘⇧W)", "Close Tab (⌘⇧W)"))
            }
        }
        .background {
            if isActive {
                Capsule(style: .continuous)
                    .fill(GitXTheme.cardSurface(scheme: scheme))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(accent.opacity(scheme == .dark ? 0.5 : 0.35), lineWidth: 1)
                    }
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.25 : 0.06),
                        radius: 4,
                        x: 0,
                        y: 1
                    )
            } else if effectiveHovered {
                Capsule(style: .continuous)
                    .fill(GitXTheme.subtleFill(scheme: scheme))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(GitXTheme.cardBorder(scheme: scheme), lineWidth: 1)
                    }
            }
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .overlay(alignment: .leading) {
            if isDropBeforeTarget {
                Capsule()
                    .fill(Color(hex: 0x3B82F6))
                    .frame(width: 2.5, height: 18)
                    .offset(x: -3.5)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hovering in
            if isScrolling {
                if !hovering && isHovered {
                    isHovered = false
                }
                return
            }
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .glassActions {
            Button(lang.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus") {
                if let newId = store.detachTabToNewWindow(repo.id, from: session.id) {
                    store.presentWindow(newId)
                } else {
                    let newId = store.openNewWindow(with: repo.id)
                    store.presentWindow(newId)
                }
            }

            let others = store.otherWindowSessions(excluding: session.id)
            if !others.isEmpty {
                GlassSubmenu(lang.t("移动到窗口", "Move to Window"), icon: "macwindow") {
                    ForEach(others) { target in
                        Button(target.isPrimary ? lang.t("主窗口 (\(target.displayTitle(in: store.repositories)))", "Main Window (\(target.displayTitle(in: store.repositories)))") : lang.t("窗口：\(target.displayTitle(in: store.repositories))", "Window: \(target.displayTitle(in: store.repositories))")) {
                            store.transferTab(repo.id, from: session.id, to: target.id, before: nil)
                        }
                    }
                }
            }

            Divider()

            Button(isPinned ? lang.t("取消固定标签", "Unpin Tab") : lang.t("固定标签", "Pin Tab"), systemImage: isPinned ? "pin.slash" : "pin") {
                store.togglePinTab(repo.id, in: session)
            }
            Divider()
            Button(lang.t("关闭标签", "Close Tab"), systemImage: "xmark") {
                store.closeTab(repo.id, in: session)
            }
            Button(lang.t("关闭其他标签", "Close Other Tabs"), systemImage: "rectangle.on.rectangle.slash") {
                store.closeOtherTabs(keeping: repo.id, in: session)
            }
            Button(lang.t("关闭全部未固定标签", "Close Unpinned Tabs"), systemImage: "xmark.rectangle") {
                store.closeAllUnpinnedTabs(in: session)
            }
        }
    }
}

// MARK: - AppKit Direct Mouse-Tracking Coordinator (Zero Titlebar Steal & Zero System Drag Hijack)

@MainActor
private final class WeakTabViewBox {
    weak var view: TabDragSourceNSView?

    init(_ view: TabDragSourceNSView) {
        self.view = view
    }
}

@MainActor
private final class TabDragCoordinator {
    static let shared = TabDragCoordinator()

    private var entries: [WeakTabViewBox] = []
    private var hoveredBarsByWindow: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]
    private var activeDragWindows: Set<ObjectIdentifier> = []

    func register(_ view: TabDragSourceNSView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        entries.append(WeakTabViewBox(view))
    }

    func unregister(_ view: TabDragSourceNSView) {
        entries.removeAll { $0.view == nil || $0.view === view }
    }

    func setBarHovered(_ hovered: Bool, view: NSView, in window: NSWindow) {
        let winId = ObjectIdentifier(window)
        let viewId = ObjectIdentifier(view)
        if hovered {
            hoveredBarsByWindow[winId, default: []].insert(viewId)
        } else {
            hoveredBarsByWindow[winId]?.remove(viewId)
            if hoveredBarsByWindow[winId]?.isEmpty == true {
                hoveredBarsByWindow.removeValue(forKey: winId)
            }
        }
        syncMovable(for: window)
    }

    func cleanupBar(view: NSView, in window: NSWindow?) {
        guard let window else { return }
        let winId = ObjectIdentifier(window)
        let viewId = ObjectIdentifier(view)
        hoveredBarsByWindow[winId]?.remove(viewId)
        if hoveredBarsByWindow[winId]?.isEmpty == true {
            hoveredBarsByWindow.removeValue(forKey: winId)
        }
        syncMovable(for: window)
    }

    func setDragging(_ dragging: Bool, in window: NSWindow) {
        let winId = ObjectIdentifier(window)
        if dragging {
            activeDragWindows.insert(winId)
        } else {
            activeDragWindows.remove(winId)
        }
        syncMovable(for: window)
    }

    private func syncMovable(for window: NSWindow) {
        let winId = ObjectIdentifier(window)
        let isHoveringBar = !(hoveredBarsByWindow[winId]?.isEmpty ?? true)
        let isDraggingTab = activeDragWindows.contains(winId)
        let shouldBeMovable = !isHoveringBar && !isDraggingTab
        if window.isMovable != shouldBeMovable {
            window.isMovable = shouldBeMovable
        }
    }

    func insertBeforeRepoId(in sessionId: UUID, at screenPoint: NSPoint, excluding draggedRepoId: UUID?) -> UUID? {
        entries.removeAll { $0.view == nil }

        let frames: [(repoId: UUID, frame: NSRect)] = entries.compactMap { box in
            guard let view = box.view,
                  view.sessionId == sessionId,
                  let window = view.window else {
                return nil
            }
            let rectInWindow = view.convert(view.bounds, to: nil)
            let screenRect = window.convertToScreen(rectInWindow)
            return (view.repoId, screenRect)
        }
        .sorted { $0.frame.minX < $1.frame.minX }

        for item in frames {
            if item.repoId == draggedRepoId { continue }
            if screenPoint.x < item.frame.midX {
                return item.repoId
            }
        }
        return nil
    }
}

// MARK: - Floating Ghost Preview Panel

@Observable
@MainActor
private final class TabDragGhostModel {
    var title: String = ""
    var accentColor: Color = Color(hex: 0x3B82F6)
    var badgeText: String? = nil
    var badgeColor: Color = Color(hex: 0x3B82F6)
}

private struct TabDragGhostView: View {
    let model: TabDragGhostModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(model.accentColor)
                .frame(width: 14, height: 14)

            Text(model.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let badge = model.badgeText {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(model.badgeColor, in: Capsule(style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            GlassMenuTint(onPanel: true)
                .background(.ultraThinMaterial)
                .clipShape(Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(model.accentColor.opacity(0.55), lineWidth: 1.2)
                }
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.42 : 0.18), radius: 14, x: 0, y: 6)
        }
        .padding(16)
        .fixedSize()
    }
}

@MainActor
private final class TabDragGhostPanel: NSPanel {
    private let model = TabDragGhostModel()
    private let hostingView: NSHostingView<TabDragGhostView>
    private var lastBadgeText: String?

    init() {
        self.hostingView = NSHostingView(rootView: TabDragGhostView(model: model))
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = hostingView
    }

    func show(title: String, accentColor: Color, badgeText: String?, badgeColor: Color, at screenPoint: NSPoint) {
        model.title = title
        model.accentColor = accentColor
        model.badgeText = badgeText
        model.badgeColor = badgeColor
        lastBadgeText = badgeText
        hostingView.layoutSubtreeIfNeeded()
        setContentSize(hostingView.fittingSize)
        move(to: screenPoint)
        orderFrontRegardless()
    }

    func update(badgeText: String?, badgeColor: Color, at screenPoint: NSPoint) {
        model.badgeColor = badgeColor
        if lastBadgeText != badgeText {
            model.badgeText = badgeText
            lastBadgeText = badgeText
            hostingView.layoutSubtreeIfNeeded()
            setContentSize(hostingView.fittingSize)
        }
        move(to: screenPoint)
    }

    private func move(to screenPoint: NSPoint) {
        let size = frame.size
        setFrameOrigin(NSPoint(x: screenPoint.x - size.width / 2, y: screenPoint.y - size.height / 2))
    }

    func dismiss() {
        orderOut(nil)
    }
}

// MARK: - Single Container Hover Lock (Prevents per-chip NSTrackingArea IPC spam while scrolling)

private struct TabBarHoverLockOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> TabBarHoverLockNSView {
        TabBarHoverLockNSView()
    }

    func updateNSView(_ nsView: TabBarHoverLockNSView, context: Context) {}
}

@MainActor
private final class TabBarHoverLockNSView: NSView {
    private weak var trackedWindow: NSWindow?
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if let window {
            TabDragCoordinator.shared.setBarHovered(true, view: self, in: window)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if let window {
            TabDragCoordinator.shared.setBarHovered(false, view: self, in: window)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if trackedWindow !== window {
            TabDragCoordinator.shared.cleanupBar(view: self, in: trackedWindow)
            trackedWindow = window
        }
    }
}

// MARK: - AppKit Drag Source View (Uses window.trackEvents, no system NSDraggingSession)

private struct TabDragSourceOverlay: NSViewRepresentable {
    let sessionId: UUID
    let repoId: UUID
    let previewTitle: String
    let accentColor: Color
    let store: AppStore
    let onTap: () -> Void
    let onTearOff: (UUID, NSPoint) -> Void

    func makeNSView(context: Context) -> TabDragSourceNSView {
        let view = TabDragSourceNSView()
        view.sessionId = sessionId
        view.repoId = repoId
        view.previewTitle = previewTitle
        view.accentColor = accentColor
        view.store = store
        view.onTap = onTap
        view.onTearOff = onTearOff
        return view
    }

    func updateNSView(_ nsView: TabDragSourceNSView, context: Context) {
        nsView.sessionId = sessionId
        nsView.repoId = repoId
        nsView.previewTitle = previewTitle
        nsView.accentColor = accentColor
        nsView.store = store
        nsView.onTap = onTap
        nsView.onTearOff = onTearOff
    }
}

@MainActor
private final class TabDragSourceNSView: NSView {
    var sessionId: UUID = UUID()
    var repoId: UUID = UUID()
    var previewTitle: String = ""
    var accentColor: Color = Color(hex: 0x3B82F6)
    weak var store: AppStore?
    var onTap: (() -> Void)?
    var onTearOff: ((UUID, NSPoint) -> Void)?

    private enum DragResolution {
        case none
        case reorderInPlace(before: UUID?)
        case transferToWindow(targetSessionId: UUID, before: UUID?)
        case tearOff
        case moveSoleWindow
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            TabDragCoordinator.shared.register(self)
        } else {
            TabDragCoordinator.shared.unregister(self)
        }
    }

    override func mouseDown(with downEvent: NSEvent) {
        guard let window else { return }

        TabDragCoordinator.shared.setDragging(true, in: window)

        let startInWindow = convert(downEvent.locationInWindow, from: nil)
        var didBeginDrag = false
        var cancelled = false
        var lastResolution: DragResolution = .none
        var lastScreenPoint = NSEvent.mouseLocation
        var activeGhostPanel: TabDragGhostPanel?

        defer {
            activeGhostPanel?.dismiss()
            activeGhostPanel = nil
            store?.activeTabDrag = nil
            TabDragCoordinator.shared.setDragging(false, in: window)
        }

        window.trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp, .keyDown],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }

            switch event.type {
            case .keyDown:
                if event.keyCode == 53 { // Escape cancels drag
                    cancelled = true
                    stop.pointee = true
                }

            case .leftMouseDragged:
                let currentLocal = self.convert(event.locationInWindow, from: nil)
                let screenPoint = NSEvent.mouseLocation
                lastScreenPoint = screenPoint

                if !didBeginDrag {
                    let distance = hypot(currentLocal.x - startInWindow.x, currentLocal.y - startInWindow.y)
                    guard distance > 5 else { return }
                    didBeginDrag = true
                    let (resolution, state, badgeText, badgeColor) = self.evaluateTarget(at: screenPoint)
                    lastResolution = resolution
                    self.store?.activeTabDrag = state
                    let panel = activeGhostPanel ?? TabDragGhostPanel()
                    activeGhostPanel = panel
                    panel.show(
                        title: self.previewTitle,
                        accentColor: self.accentColor,
                        badgeText: badgeText,
                        badgeColor: badgeColor,
                        at: screenPoint
                    )
                } else {
                    let (resolution, state, badgeText, badgeColor) = self.evaluateTarget(at: screenPoint)
                    lastResolution = resolution
                    if self.store?.activeTabDrag != state {
                        self.store?.activeTabDrag = state
                    }
                    activeGhostPanel?.update(badgeText: badgeText, badgeColor: badgeColor, at: screenPoint)
                }

            case .leftMouseUp:
                lastScreenPoint = NSEvent.mouseLocation
                stop.pointee = true

            default:
                break
            }
        }

        // Cleanup ghost and visual drag indicator immediately
        activeGhostPanel?.dismiss()
        activeGhostPanel = nil
        store?.activeTabDrag = nil

        guard !cancelled else { return }

        if !didBeginDrag {
            let releaseLocal = convert(NSApp.currentEvent?.locationInWindow ?? downEvent.locationInWindow, from: nil)
            if bounds.contains(releaseLocal) {
                let tap = onTap
                DispatchQueue.main.async {
                    tap?()
                }
            }
            return
        }

        let capturedResolution = lastResolution
        let capturedPoint = lastScreenPoint
        let capturedRepoId = repoId
        let capturedSessionId = sessionId
        let capturedStore = store
        let capturedOnTearOff = onTearOff

        DispatchQueue.main.async {
            switch capturedResolution {
            case .none:
                break
            case let .reorderInPlace(beforeId):
                guard let store = capturedStore,
                      let sourceSession = store.session(for: capturedSessionId) else { return }
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    store.reorderTab(capturedRepoId, before: beforeId, in: sourceSession)
                }
            case let .transferToWindow(targetId, beforeId):
                guard let store = capturedStore else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    store.transferTab(capturedRepoId, from: capturedSessionId, to: targetId, before: beforeId)
                }
            case .tearOff:
                capturedOnTearOff?(capturedRepoId, capturedPoint)
            case .moveSoleWindow:
                capturedStore?.moveWindow(for: capturedSessionId, toDropPoint: capturedPoint)
            }
        }
    }

    private func evaluateTarget(at screenPoint: NSPoint) -> (
        resolution: DragResolution,
        state: ActiveTabDragState,
        badgeText: String?,
        badgeColor: Color
    ) {
        guard let store, let sourceSession = store.session(for: sessionId) else {
            return (.none, ActiveTabDragState(repoId: repoId, sourceSessionId: sessionId), nil, Color(hex: 0x3B82F6))
        }

        let canTearOff = sourceSession.isPrimary || sourceSession.openTabRepoIds.count > 1
        let hitSessionId = store.frontmostWindowSessionId(atScreenPoint: screenPoint)

        if let hitSessionId, hitSessionId != sessionId {
            // Hovering over another GitX window
            let targetFrame = store.windowFrame(for: hitSessionId)
            let isInTabBarZone = targetFrame.map { screenPoint.y >= $0.maxY - 64 } ?? false
            let insertBefore = isInTabBarZone
                ? TabDragCoordinator.shared.insertBeforeRepoId(in: hitSessionId, at: screenPoint, excluding: repoId)
                : nil
            let state = ActiveTabDragState(
                repoId: repoId,
                sourceSessionId: sessionId,
                hoveredTargetSessionId: hitSessionId,
                hoveredInsertBeforeRepoId: insertBefore,
                willTearOffToNewWindow: false
            )
            return (.transferToWindow(targetSessionId: hitSessionId, before: insertBefore), state, L10n.t("松手移入窗口", "Drop to move"), Color(hex: 0x3B82F6))
        }

        if hitSessionId == sessionId, let sourceFrame = store.windowFrame(for: sessionId) {
            if screenPoint.y >= sourceFrame.maxY - 56 {
                // Reordering inside the source tab bar
                let insertBefore = TabDragCoordinator.shared.insertBeforeRepoId(in: sessionId, at: screenPoint, excluding: repoId)
                let state = ActiveTabDragState(
                    repoId: repoId,
                    sourceSessionId: sessionId,
                    hoveredTargetSessionId: sessionId,
                    hoveredInsertBeforeRepoId: insertBefore,
                    willTearOffToNewWindow: false
                )
                return (.reorderInPlace(before: insertBefore), state, nil, Color(hex: 0x3B82F6))
            }

            // Pulled downward away from the tab bar inside the same window
            if canTearOff {
                let state = ActiveTabDragState(
                    repoId: repoId,
                    sourceSessionId: sessionId,
                    hoveredTargetSessionId: nil,
                    hoveredInsertBeforeRepoId: nil,
                    willTearOffToNewWindow: true
                )
                return (.tearOff, state, L10n.t("松手新建窗口", "Drop for new window"), Color(hex: 0xF06A4E))
            } else {
                let state = ActiveTabDragState(
                    repoId: repoId,
                    sourceSessionId: sessionId,
                    hoveredTargetSessionId: nil,
                    hoveredInsertBeforeRepoId: nil,
                    willTearOffToNewWindow: false
                )
                return (.none, state, nil, Color(hex: 0x3B82F6))
            }
        }

        // Outside every GitX window
        if canTearOff {
            let state = ActiveTabDragState(
                repoId: repoId,
                sourceSessionId: sessionId,
                hoveredTargetSessionId: nil,
                hoveredInsertBeforeRepoId: nil,
                willTearOffToNewWindow: true
            )
            return (.tearOff, state, L10n.t("松手新建窗口", "Drop for new window"), Color(hex: 0xF06A4E))
        } else {
            let state = ActiveTabDragState(
                repoId: repoId,
                sourceSessionId: sessionId,
                hoveredTargetSessionId: nil,
                hoveredInsertBeforeRepoId: nil,
                willTearOffToNewWindow: false
            )
            return (.moveSoleWindow, state, L10n.t("松手移动窗口", "Drop to move window"), Color(hex: 0x3B82F6))
        }
    }
}

// MARK: - SwiftUI Drop Delegate (Preserved for Sidebar -> TabBar Dragging)

private struct TabBarDropDelegate: DropDelegate {
    let onTargetChange: (Bool) -> Void
    let onUpdate: () -> Void
    let onPerformTransfer: (UUID?, UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        onTargetChange(true)
    }

    func dropExited(info: DropInfo) {
        onTargetChange(false)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        onUpdate()
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargetChange(false)
        guard let provider = info.itemProviders(for: [.plainText]).first else {
            return false
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let string = object as? String,
                  let decoded = TabDragPayload.decode(string) else {
                return
            }
            DispatchQueue.main.async {
                onPerformTransfer(decoded.sourceSessionId, decoded.repoId)
            }
        }
        return true
    }
}
