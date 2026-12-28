import AppKit
import SwiftUI

// MARK: - Data Model

enum GlassMenuHeaderIcon {
    case dot(Color)
    case symbol(String, Color)
    case badge(String, Color)
}

struct GlassMenuHeader {
    let title: String
    var subtitle: String? = nil
    var badgeText: String? = nil
    var badgeTint: Color = .secondary
    var icon: GlassMenuHeaderIcon? = nil
}

struct GlassMenuAction: Identifiable {
    let id = UUID()
    let title: String
    var icon: String
    var tint: Color
    var trailingText: String? = nil
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void
}

enum GlassMenuSubmenuItem: Identifiable {
    case option(GlassMenuSubmenuOption)
    case divider(UUID = UUID())

    var id: UUID {
        switch self {
        case .option(let opt): return opt.id
        case .divider(let id): return id
        }
    }
}

struct GlassMenuSubmenuOption: Identifiable {
    let id = UUID()
    let title: String
    var icon: String? = nil
    var dotColor: Color? = nil
    var tint: Color = .secondary
    var trailingSymbol: String? = nil
    var trailingTint: Color = .secondary
    let action: () -> Void
}

struct GlassMenuSubmenu: Identifiable {
    let id = UUID()
    let title: String
    var icon: String
    var tint: Color
    var countBadge: String? = nil
    let items: [GlassMenuSubmenuItem]
}

enum GlassMenuEntry: Identifiable {
    case action(GlassMenuAction)
    case submenu(GlassMenuSubmenu)
    case divider(UUID = UUID())

    var id: UUID {
        switch self {
        case .action(let item): return item.id
        case .submenu(let item): return item.id
        case .divider(let id): return id
        }
    }
}

struct GlassContextMenuContent {
    var header: GlassMenuHeader? = nil
    var width: CGFloat = 248
    var entries: [GlassMenuEntry]
}

// MARK: - Pure Layout Calculator (Testable)

enum GlassContextMenuLayout {
    static func panelFrame(
        anchorPoint: NSPoint,
        contentSize: NSSize,
        shadowInset: CGFloat,
        visibleFrame: NSRect,
        screenMargin: CGFloat = 10
    ) -> NSRect {
        let panelWidth = contentSize.width + shadowInset * 2
        let panelHeight = contentSize.height + shadowInset * 2

        let minContentX = visibleFrame.minX + screenMargin
        let maxContentX = max(minContentX, visibleFrame.maxX - screenMargin - contentSize.width)
        let minContentY = visibleFrame.minY + screenMargin
        let maxContentY = max(minContentY, visibleFrame.maxY - screenMargin - contentSize.height)

        // Default: open downward-right from cursor; flip horizontally/vertically if clipped.
        var contentX = anchorPoint.x + 2
        if contentX + contentSize.width > visibleFrame.maxX - screenMargin {
            contentX = anchorPoint.x - contentSize.width - 2
        }
        contentX = min(max(contentX, minContentX), maxContentX)

        var contentY = anchorPoint.y - contentSize.height - 2
        if contentY < visibleFrame.minY + screenMargin {
            let flippedY = anchorPoint.y + 4
            if flippedY + contentSize.height <= visibleFrame.maxY - screenMargin {
                contentY = flippedY
            }
        }
        contentY = min(max(contentY, minContentY), maxContentY)

        return NSRect(
            x: round(contentX - shadowInset),
            y: round(contentY - shadowInset),
            width: ceil(panelWidth),
            height: ceil(panelHeight)
        )
    }

    static func panelFrame(
        anchorRect: NSRect,
        contentSize: NSSize,
        shadowInset: CGFloat,
        visibleFrame: NSRect,
        alignTrailing: Bool = true,
        screenMargin: CGFloat = 10
    ) -> NSRect {
        let panelWidth = contentSize.width + shadowInset * 2
        let panelHeight = contentSize.height + shadowInset * 2

        let minContentX = visibleFrame.minX + screenMargin
        let maxContentX = max(minContentX, visibleFrame.maxX - screenMargin - contentSize.width)
        let minContentY = visibleFrame.minY + screenMargin
        let maxContentY = max(minContentY, visibleFrame.maxY - screenMargin - contentSize.height)

        var contentX = alignTrailing ? (anchorRect.maxX - contentSize.width) : anchorRect.minX
        contentX = min(max(contentX, minContentX), maxContentX)

        // Prefer opening just below the button; flip above if not enough space below.
        var contentY = anchorRect.minY - contentSize.height - 6
        if contentY < visibleFrame.minY + screenMargin {
            let aboveY = anchorRect.maxY + 6
            if aboveY + contentSize.height <= visibleFrame.maxY - screenMargin {
                contentY = aboveY
            }
        }
        contentY = min(max(contentY, minContentY), maxContentY)

        return NSRect(
            x: round(contentX - shadowInset),
            y: round(contentY - shadowInset),
            width: ceil(panelWidth),
            height: ceil(panelHeight)
        )
    }

    static func resizedPanelFrame(
        currentFrame: NSRect,
        newContentSize: NSSize,
        shadowInset: CGFloat,
        visibleFrame: NSRect,
        screenMargin: CGFloat = 10
    ) -> NSRect {
        let currentTopContentY = currentFrame.maxY - shadowInset
        let currentLeftContentX = currentFrame.minX + shadowInset

        let minContentX = visibleFrame.minX + screenMargin
        let maxContentX = max(minContentX, visibleFrame.maxX - screenMargin - newContentSize.width)
        let minContentY = visibleFrame.minY + screenMargin
        let maxContentY = max(minContentY, visibleFrame.maxY - screenMargin - newContentSize.height)

        let clampedX = min(max(currentLeftContentX, minContentX), maxContentX)
        let clampedY = min(max(currentTopContentY - newContentSize.height, minContentY), maxContentY)

        return NSRect(
            x: round(clampedX - shadowInset),
            y: round(clampedY - shadowInset),
            width: ceil(newContentSize.width + shadowInset * 2),
            height: ceil(newContentSize.height + shadowInset * 2)
        )
    }
}

// MARK: - Floating NSPanel Controller

@MainActor
final class GlassContextMenuController {
    static let shared = GlassContextMenuController()

    private var panel: NSPanel?
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var onDismissCallback: (() -> Void)?
    private var currentVisibleFrame: NSRect = .zero
    private var activeAnchorRect: NSRect?
    private let shadowInset: CGFloat = 0
    private let cornerRadius: CGFloat = 14

    private init() {}

    func show(
        content: GlassContextMenuContent,
        atScreenPoint point: NSPoint,
        owner: NSWindow?,
        colorScheme: ColorScheme,
        language: AppLanguage,
        onDismiss: (() -> Void)? = nil
    ) {
        guard !content.entries.isEmpty else { return }
        dismiss()
        onDismissCallback = onDismiss
        activeAnchorRect = nil

        let screen = screenContaining(point: point) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        currentVisibleFrame = visibleFrame

        let hostingView = makeHostingView(
            content: content,
            colorScheme: colorScheme,
            language: language
        )
        let fitted = fittedContentSize(for: hostingView, targetWidth: content.width)
        let frame = GlassContextMenuLayout.panelFrame(
            anchorPoint: point,
            contentSize: fitted,
            shadowInset: shadowInset,
            visibleFrame: visibleFrame
        )
        presentPanel(hostingView: hostingView, frame: frame, owner: owner)
    }

    func show(
        content: GlassContextMenuContent,
        anchoredTo anchorRect: NSRect,
        alignTrailing: Bool = true,
        owner: NSWindow?,
        colorScheme: ColorScheme,
        language: AppLanguage,
        onDismiss: (() -> Void)? = nil
    ) {
        guard !content.entries.isEmpty else { return }
        dismiss()
        onDismissCallback = onDismiss
        activeAnchorRect = anchorRect

        let center = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = screenContaining(point: center) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        currentVisibleFrame = visibleFrame

        let hostingView = makeHostingView(
            content: content,
            colorScheme: colorScheme,
            language: language
        )
        let fitted = fittedContentSize(for: hostingView, targetWidth: content.width)
        let frame = GlassContextMenuLayout.panelFrame(
            anchorRect: anchorRect,
            contentSize: fitted,
            shadowInset: shadowInset,
            visibleFrame: visibleFrame,
            alignTrailing: alignTrailing
        )
        presentPanel(hostingView: hostingView, frame: frame, owner: owner)
    }

    func showActions<Actions: View>(
        at point: NSPoint, owner: NSWindow?, scheme: ColorScheme, language: AppLanguage,
        @ViewBuilder actions: () -> Actions
    ) {
        dismiss()
        let visible = (screenContaining(point: point) ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        currentVisibleFrame = visible
        let width: CGFloat = language.isEnglish ? 304 : 256
        let menu = GlassMenuList(width: width, maxHeight: min(560, visible.height - 24),
                                 dismiss: { [weak self] in self?.dismiss() }, actions: actions)
            .background { GlassMenuTint(onPanel: true) }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(scheme == .dark ? 0.16 : 0.68))
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .environment(\.colorScheme, scheme)
            .environment(\.appLanguage, language)
            .environment(\.locale, language.locale)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                self?.resizeActivePanel(to: size)
            }
        let host = NSHostingView(rootView: AnyView(menu))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        let frame = GlassContextMenuLayout.panelFrame(
            anchorPoint: point, contentSize: fittedContentSize(for: host, targetWidth: width),
            shadowInset: shadowInset, visibleFrame: visible
        )
        presentPanel(hostingView: host, frame: frame, owner: owner)
    }

    func dismiss() {
        removeMonitors()
        activeAnchorRect = nil
        if let existing = panel {
            existing.orderOut(nil)
            existing.contentView = nil
            panel = nil
        }
        let callback = onDismissCallback
        onDismissCallback = nil
        callback?()
    }

    private func makeHostingView(
        content: GlassContextMenuContent,
        colorScheme: ColorScheme,
        language: AppLanguage
    ) -> NSHostingView<AnyView> {
        let rootView = AnyView(
            GlassContextMenuPanelView(
                content: content,
                cornerRadius: cornerRadius,
                maxHeight: min(520, currentVisibleFrame.height - 34),
                onDismiss: { [weak self] in
                    self?.dismiss()
                },
                onContentSizeChange: { [weak self] newSize in
                    self?.resizeActivePanel(to: newSize)
                }
            )
            .environment(\.colorScheme, colorScheme)
            .environment(\.appLanguage, language)
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        return hostingView
    }

    private func fittedContentSize(for hostingView: NSHostingView<AnyView>, targetWidth: CGFloat) -> NSSize {
        hostingView.frame = NSRect(x: 0, y: 0, width: targetWidth + shadowInset * 2, height: 1000)
        hostingView.layoutSubtreeIfNeeded()
        let raw = hostingView.fittingSize
        let contentW = max(targetWidth, raw.width - shadowInset * 2)
        let contentH = max(36, raw.height - shadowInset * 2)
        return NSSize(width: contentW, height: contentH)
    }

    private func resizeActivePanel(to newContentSize: NSSize) {
        guard let panel, newContentSize.width > 10, newContentSize.height > 10 else { return }
        let updated = GlassContextMenuLayout.resizedPanelFrame(
            currentFrame: panel.frame,
            newContentSize: newContentSize,
            shadowInset: shadowInset,
            visibleFrame: currentVisibleFrame
        )
        if abs(updated.height - panel.frame.height) > 0.5
            || abs(updated.width - panel.frame.width) > 0.5
            || abs(updated.origin.y - panel.frame.origin.y) > 0.5 {
            panel.setFrame(updated, display: true, animate: false)
            panel.invalidateShadow()
        }
    }

    private func presentPanel(hostingView: NSHostingView<AnyView>, frame: NSRect, owner: NSWindow?) {
        let newPanel = GlassContextMenuPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.worksWhenModal = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .popUpMenu
        newPanel.isMovable = false
        newPanel.hidesOnDeactivate = true
        newPanel.collectionBehavior = [.transient, .moveToActiveSpace, .ignoresCycle]
        newPanel.appearance = owner?.effectiveAppearance

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        container.autoresizingMask = [.width, .height]
        container.material = .popover
        container.blendingMode = .behindWindow
        container.state = .active
        container.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true

        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)

        newPanel.contentView = container
        newPanel.setFrame(frame, display: true)
        newPanel.alphaValue = 0
        newPanel.orderFrontRegardless()
        newPanel.invalidateShadow()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.11
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            newPanel.animator().alphaValue = 1
        }

        panel = newPanel
        installMonitors(for: newPanel, owner: owner)
    }

    private func installMonitors(for panel: NSPanel, owner: NSWindow?) {
        removeMonitors()

        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            guard let self, let panel = self.panel else { return event }

            if event.type == .scrollWheel {
                // Keep long menus scrollable, but don't leave them floating over a moved row.
                if event.window !== panel && event.momentumPhase.isEmpty {
                    self.dismiss()
                }
                return event
            }

            if event.type == .keyDown {
                if event.keyCode == 53 { // Escape
                    self.dismiss()
                    return nil
                }
                return event
            }

            let screenPoint = NSEvent.mouseLocation
            let hitRect = shadowInset > 0
                ? panel.frame.insetBy(dx: self.shadowInset - 4, dy: self.shadowInset - 4)
                : panel.frame
            if !hitRect.contains(screenPoint) {
                let clickedOwnAnchor = event.type == .leftMouseDown
                    && (self.activeAnchorRect?.contains(screenPoint) ?? false)
                self.dismiss()
                if clickedOwnAnchor {
                    return nil
                }
            }
            return event
        }

        // Notifications queued for a previous menu must not dismiss a replacement.
        let dismissPresentedMenu: @Sendable () -> Void = { [weak self, weak panel] in
            Task { @MainActor [weak self, weak panel] in
                guard let panel, self?.panel === panel else { return }
                self?.dismiss()
            }
        }
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { _ in dismissPresentedMenu() }

        let nc = NotificationCenter.default
        notificationObservers.append(nc.addObserver(
            forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
        ) { _ in dismissPresentedMenu() })
        if let owner {
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                         NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.willBeginSheetNotification] {
                notificationObservers.append(nc.addObserver(
                    forName: name, object: owner, queue: .main
                ) { _ in dismissPresentedMenu() })
            }
        }
    }

    private func removeMonitors() {
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let globalEventMonitor {
            NSEvent.removeMonitor(globalEventMonitor)
            self.globalEventMonitor = nil
        }
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edgeLength = cornerRadius * 2 + 2
        let size = NSSize(width: edgeLength, height: edgeLength)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }
}

private final class GlassContextMenuPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - SwiftUI Menu Surface

private struct GlassContextMenuPanelView: View {
    let content: GlassContextMenuContent
    let cornerRadius: CGFloat
    let maxHeight: CGFloat
    let onDismiss: () -> Void
    let onContentSizeChange: (NSSize) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var expandedSubmenuId: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let header = content.header {
                menuHeaderView(header)
                GlassHairlineDivider()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }

            ForEach(content.entries) { entry in
                switch entry {
                case .action(let item):
                    GlassContextMenuActionRow(item: item) {
                        onDismiss()
                        item.action()
                    }
                case .submenu(let submenu):
                    GlassContextMenuSubmenuSection(
                        submenu: submenu,
                        isExpanded: expandedSubmenuId == submenu.id,
                        onToggle: {
                            withAnimation(.easeOut(duration: 0.16)) {
                                expandedSubmenuId = expandedSubmenuId == submenu.id ? nil : submenu.id
                            }
                        },
                        onSelect: { action in
                            onDismiss()
                            action()
                        }
                    )
                case .divider:
                    GlassHairlineDivider()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                }
            }
        }
        .glassMenuScrollLimit(maxHeight)
        .padding(7)
        .frame(width: content.width, alignment: .leading)
        .background { GlassMenuTint(onPanel: true) }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                    lineWidth: 1
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius - 0.5, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(scheme == .dark ? 0.12 : 0.72),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .background(
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.size) { _, newSize in
                        onContentSizeChange(newSize)
                    }
                    .onAppear {
                        onContentSizeChange(geo.size)
                    }
            }
        )
    }

    private func menuHeaderView(_ header: GlassMenuHeader) -> some View {
        HStack(spacing: 7) {
            if let icon = header.icon {
                switch icon {
                case .dot(let color):
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                case .symbol(let name, let color):
                    Image(systemName: name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                case .badge(let label, let color):
                    Text(label)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(color, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(header.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle = header.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if let badgeText = header.badgeText {
                Text(badgeText)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(header.badgeTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        header.badgeTint.opacity(scheme == .dark ? 0.22 : 0.13),
                        in: Capsule(style: .continuous)
                    )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct GlassContextMenuActionRow: View {
    let item: GlassMenuAction
    let onTrigger: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    private var iconColor: Color {
        item.isDestructive ? Color(hex: 0xEF4444) : item.tint
    }

    var body: some View {
        Button {
            guard !item.isDisabled else { return }
            onTrigger()
        } label: {
            HStack(spacing: 8.5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            iconColor.opacity(
                                isHovered && !item.isDisabled
                                    ? (scheme == .dark ? 0.28 : 0.18)
                                    : (scheme == .dark ? 0.18 : 0.12)
                            )
                        )
                        .frame(width: 22, height: 22)
                    Image(systemName: item.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                Text(item.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(
                        item.isDestructive
                            ? (isHovered ? Color(hex: 0xEF4444) : Color(hex: 0xEF4444).opacity(0.9))
                            : Color.primary
                    )
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 6)

                if let trailingText = item.trailingText {
                    Text(trailingText)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5.5)
            .background {
                GlassMenuHighlight(hovered: isHovered && !item.isDisabled, destructive: item.isDestructive)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(item.isDisabled ? 0.42 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(item.isDisabled)
        .onHover { isHovered = $0 }
    }
}

private struct GlassContextMenuSubmenuSection: View {
    let submenu: GlassMenuSubmenu
    let isExpanded: Bool
    let onToggle: () -> Void
    let onSelect: (@escaping () -> Void) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: onToggle) {
                HStack(spacing: 8.5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(
                                submenu.tint.opacity(
                                    (isHovered || isExpanded)
                                        ? (scheme == .dark ? 0.28 : 0.18)
                                        : (scheme == .dark ? 0.18 : 0.12)
                                )
                            )
                            .frame(width: 22, height: 22)
                        Image(systemName: submenu.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(submenu.tint)
                    }

                    Text(submenu.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    if let countBadge = submenu.countBadge {
                        Text(countBadge)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.15), value: isExpanded)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5.5)
                .background {
                    GlassMenuHighlight(hovered: isHovered, selected: isExpanded)
                }
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                Group {
                    if submenu.items.count > 7 {
                        ScrollView(.vertical, showsIndicators: true) {
                            submenuItemsList
                        }
                        .frame(maxHeight: 220)
                    } else {
                        submenuItemsList
                    }
                }
                .padding(5)
                .glassFieldSurface()
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var submenuItemsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(submenu.items) { entry in
                switch entry {
                case .option(let option):
                    GlassContextMenuSubmenuOptionRow(option: option) {
                        onSelect(option.action)
                    }
                case .divider:
                    GlassHairlineDivider()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
            }
        }
    }
}

private struct GlassContextMenuSubmenuOptionRow: View {
    let option: GlassMenuSubmenuOption
    let onTrigger: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTrigger) {
            HStack(spacing: 7.5) {
                if let dotColor = option.dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                        .padding(.leading, 3)
                } else if let icon = option.icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(option.tint)
                        .frame(width: 14)
                }

                Text(option.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                if let trailingSymbol = option.trailingSymbol {
                    Image(systemName: trailingSymbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(option.trailingTint)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background {
                GlassMenuHighlight(hovered: isHovered)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Non-Intrusive Right-Click Catcher

private struct RightClickCatcherRepresentable: NSViewRepresentable {
    let onRightClick: (NSPoint, NSWindow?) -> Void

    func makeNSView(context: Context) -> RightClickCatcherNSView {
        let view = RightClickCatcherNSView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherNSView, context: Context) {
        nsView.onRightClick = onRightClick
    }
}

private final class RightClickCatcherNSView: NSView {
    var onRightClick: ((NSPoint, NSWindow?) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isContextTrigger = event.type == .rightMouseDown
            || event.type == .rightMouseUp
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        return isContextTrigger ? super.hitTest(point) : nil
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(NSEvent.mouseLocation, window)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?(NSEvent.mouseLocation, window)
        } else {
            super.mouseDown(with: event)
        }
    }
}

private struct GlassContextMenuModifier: ViewModifier {
    let contentBuilder: () -> GlassContextMenuContent

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    func body(content: Content) -> some View {
        content.overlay {
            RightClickCatcherRepresentable { screenPoint, owner in
                let menuContent = contentBuilder()
                GlassContextMenuController.shared.show(
                    content: menuContent,
                    atScreenPoint: screenPoint,
                    owner: owner,
                    colorScheme: scheme,
                    language: lang
                )
            }
        }
    }
}

private struct GlassActionsModifier<Actions: View>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @ViewBuilder let actions: () -> Actions

    func body(content: Content) -> some View {
        content.overlay {
            RightClickCatcherRepresentable { point, owner in
                GlassContextMenuController.shared.showActions(
                    at: point, owner: owner, scheme: scheme, language: lang, actions: actions
                )
            }
        }
    }
}

extension View {
    func glassActions<Actions: View>(@ViewBuilder _ actions: @escaping () -> Actions) -> some View {
        modifier(GlassActionsModifier(actions: actions))
    }

    func glassContextMenu(_ content: @escaping () -> GlassContextMenuContent) -> some View {
        modifier(GlassContextMenuModifier(contentBuilder: content))
    }
}

// MARK: - Glass Menu Anchor Button (Replaces System `Menu` for `...` Buttons)

struct GlassMenuAnchorButton<Label: View>: View {
    var alignTrailing: Bool = true
    var helpText: String = ""
    let content: () -> GlassContextMenuContent
    @ViewBuilder let label: (_ isHovered: Bool, _ isOpen: Bool) -> Label

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @State private var isHovered = false
    @State private var isOpen = false
    @State private var anchorView: NSView?

    var body: some View {
        Button {
            if isOpen {
                GlassContextMenuController.shared.dismiss()
                return
            }
            let menuContent = content()
            guard !menuContent.entries.isEmpty else { return }
            isOpen = true
            if let anchorView, let window = anchorView.window {
                let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
                let rectOnScreen = window.convertToScreen(rectInWindow)
                GlassContextMenuController.shared.show(
                    content: menuContent,
                    anchoredTo: rectOnScreen,
                    alignTrailing: alignTrailing,
                    owner: window,
                    colorScheme: scheme,
                    language: lang
                ) {
                    isOpen = false
                }
            } else {
                GlassContextMenuController.shared.show(
                    content: menuContent,
                    atScreenPoint: NSEvent.mouseLocation,
                    owner: NSApp.keyWindow,
                    colorScheme: scheme,
                    language: lang
                ) {
                    isOpen = false
                }
            }
        } label: {
            label(isHovered, isOpen)
                .background(AnchorViewResolver(anchorView: $anchorView))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct AnchorViewResolver: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            self.anchorView = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async {
                self.anchorView = nsView
            }
        }
    }
}
