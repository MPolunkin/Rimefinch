import AppKit
import SwiftUI

/// Both pages share this window. Changing SwiftUI content must never move its top edge.
final class ControlsPanel: NSPanel {
    private var outsideClick: Any?
    private var localClick: Any?
    private weak var anchor: NSStatusBarButton?

    init(content: FieldControls) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 344, height: 484),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = []
        contentViewController = host
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        title = "Rimefinch controls"
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func placement(anchor: CGRect, usable: CGRect) -> CGRect {
        let inside = usable.insetBy(dx: 6, dy: 6)
        let width = min(344, inside.width)
        let top = min(inside.maxY, max(inside.minY + min(484, inside.height), anchor.minY - 6))
        let height = min(484, top - inside.minY)
        let x = min(max(anchor.midX - width / 2, inside.minX), inside.maxX - width)
        return CGRect(x: floor(x), y: floor(top - height), width: width, height: height)
    }

    func show(below button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen else { return }
        anchor = button
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        setFrame(Self.placement(anchor: rect, usable: screen.visibleFrame), display: true)
        makeKeyAndOrderFront(nil)
        guard outsideClick == nil else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismiss() }
        localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let self, event.window !== self, event.window !== self.anchor?.window {
                self.dismiss()
            }
            return event
        }
    }

    func dismiss() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        outsideClick = nil
        localClick = nil
        orderOut(nil)
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
}
