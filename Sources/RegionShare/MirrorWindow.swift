import AppKit

/// Covers the whole virtual display, including its menu bar, with the captured region.
final class MirrorWindow: NSWindow {
    init(layer: CALayer) {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .black
        level = NSWindow.Level(NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        animationBehavior = .none

        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        contentView = view
    }

    func cover(_ screen: NSScreen) {
        setFrame(screen.frame, display: true)
        orderFrontRegardless()
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
