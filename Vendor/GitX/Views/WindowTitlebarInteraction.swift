import AppKit
import SwiftUI

@MainActor
enum WindowTitlebarZoom {
    private static let restoreFrames = NSMapTable<NSWindow, NSValue>.weakToStrongObjects()

    static func isEffectivelyMaximized(
        frame: NSRect,
        visibleFrame: NSRect,
        tolerance: CGFloat = 2.0
    ) -> Bool {
        abs(frame.minX - visibleFrame.minX) <= tolerance
            && abs(frame.minY - visibleFrame.minY) <= tolerance
            && abs(frame.width - visibleFrame.width) <= tolerance
            && abs(frame.height - visibleFrame.height) <= tolerance
    }

    static func clampFrame(_ frame: NSRect, within visibleFrame: NSRect) -> NSRect {
        let width = min(frame.width, visibleFrame.width)
        let height = min(frame.height, visibleFrame.height)
        let maxX = visibleFrame.maxX - width
        let maxY = visibleFrame.maxY - height
        let x = min(max(frame.minX, visibleFrame.minX), maxX)
        let y = min(max(frame.minY, visibleFrame.minY), maxY)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func nextFrame(
        currentFrame: NSRect,
        visibleFrame: NSRect,
        savedRestoreFrame: NSRect?
    ) -> (targetFrame: NSRect, newSavedRestoreFrame: NSRect?) {
        if !isEffectivelyMaximized(frame: currentFrame, visibleFrame: visibleFrame) {
            return (targetFrame: visibleFrame, newSavedRestoreFrame: currentFrame)
        }

        if let saved = savedRestoreFrame,
           !isEffectivelyMaximized(frame: saved, visibleFrame: visibleFrame) {
            return (targetFrame: clampFrame(saved, within: visibleFrame), newSavedRestoreFrame: nil)
        }

        let fallbackWidth = min(1320, visibleFrame.width * 0.85)
        let fallbackHeight = min(840, visibleFrame.height * 0.85)
        let fallbackOrigin = NSPoint(
            x: visibleFrame.midX - fallbackWidth / 2,
            y: visibleFrame.midY - fallbackHeight / 2
        )
        let fallbackFrame = NSRect(origin: fallbackOrigin, size: NSSize(width: fallbackWidth, height: fallbackHeight))
        return (targetFrame: clampFrame(fallbackFrame, within: visibleFrame), newSavedRestoreFrame: nil)
    }

    static func toggle(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let screen = window.screen ?? NSScreen.main else {
            return
        }

        let saved = restoreFrames.object(forKey: window)?.rectValue
        let decision = nextFrame(
            currentFrame: window.frame,
            visibleFrame: screen.visibleFrame,
            savedRestoreFrame: saved
        )

        if let newSaved = decision.newSavedRestoreFrame {
            restoreFrames.setObject(NSValue(rect: newSaved), forKey: window)
        } else {
            restoreFrames.removeObject(forKey: window)
        }

        window.setFrame(decision.targetFrame, display: true, animate: true)
    }
}

struct TitlebarDragZoomArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitlebarDragZoomNSView {
        TitlebarDragZoomNSView()
    }

    func updateNSView(_ nsView: TitlebarDragZoomNSView, context: Context) {}
}

@MainActor
final class TitlebarDragZoomNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            WindowTitlebarZoom.toggle(window)
            return
        }
        if event.clickCount == 1 {
            window.performDrag(with: event)
        }
    }
}
