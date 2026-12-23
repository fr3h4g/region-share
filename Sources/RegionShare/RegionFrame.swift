import AppKit

/// Outlines the shared region. The outline lets clicks through; the tab moves the region
/// and the corner resizes it, unless the region is locked. None of it is visible to the people watching.
@MainActor
final class RegionFrame {
    private static let border: CGFloat = 3
    private static let tabSize = CGSize(width: 64, height: 20)
    private static let cornerSize = CGSize(width: 20, height: 20)

    /// Called with a new rectangle in AppKit global coordinates.
    var onMove: ((CGRect) -> Void)?
    var onResize: ((CGRect) -> Void)?

    private let outline = RegionFrame.panel(level: .floating)
    private let tab = RegionFrame.panel(level: .statusBar)
    private let corner = RegionFrame.panel(level: .statusBar)
    private var rect = CGRect.zero

    /// Orange while paused, red while live.
    var isPaused = false {
        didSet {
            let color: NSColor = isPaused ? .systemOrange : .systemRed
            (outline.contentView as? OutlineView)?.color = color
            (tab.contentView as? HandleView)?.color = color
            (corner.contentView as? HandleView)?.color = color
        }
    }

    init() {
        outline.ignoresMouseEvents = true
        outline.contentView = OutlineView(border: Self.border)

        tab.contentView = HandleView(symbol: "arrow.up.and.down.and.arrow.left.and.right", cursor: .openHand, tip: "Drag to move the shared region",
            begin: { [weak self] in self?.rect ?? .zero },
            drag: { [weak self] start, delta in self?.onMove?(start.offsetBy(dx: delta.x, dy: delta.y)) })

        corner.contentView = HandleView(symbol: "arrow.up.left.and.arrow.down.right", cursor: .crosshair, tip: "Drag to resize the shared region",
            begin: { [weak self] in self?.rect ?? .zero },
            drag: { [weak self] start, delta in
                // The top-left corner stays put.
                let width = max(start.width + delta.x, Region.minimumSize.width)
                let height = max(start.height - delta.y, Region.minimumSize.height)
                self?.onResize?(CGRect(x: start.minX, y: start.maxY - height, width: width, height: height))
            })
    }

    func show(around rect: CGRect, on screen: NSScreen, showsHandles: Bool) {
        self.rect = rect
        outline.setFrame(rect.insetBy(dx: -Self.border, dy: -Self.border), display: true)

        let above = rect.maxY + Self.border
        let fitsAbove = above + Self.tabSize.height <= screen.visibleFrame.maxY
        tab.setFrame(CGRect(origin: CGPoint(x: rect.midX - Self.tabSize.width / 2,
                                            y: fitsAbove ? above : min(rect.maxY, screen.visibleFrame.maxY) - Self.tabSize.height),
                            size: Self.tabSize), display: true)
        corner.setFrame(CGRect(origin: CGPoint(x: rect.maxX - Self.cornerSize.width, y: rect.minY),
                               size: Self.cornerSize), display: true)
        outline.orderFrontRegardless()
        for handle in [tab, corner] {
            if showsHandles { handle.orderFrontRegardless() } else { handle.orderOut(nil) }
        }
    }

    func hide() {
        [outline, tab, corner].forEach { $0.orderOut(nil) }
    }

    private static func panel(level: NSWindow.Level) -> NSPanel {
        let panel = FramePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = level
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return panel
    }
}

private final class FramePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class OutlineView: NSView {
    private let border: CGFloat
    var color = NSColor.systemRed { didSet { needsDisplay = true } }

    init(border: CGFloat) {
        self.border = border
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        color.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: border / 2, dy: border / 2))
        path.lineWidth = border
        path.stroke()
    }
}

private final class HandleView: NSView {
    var color = NSColor.systemRed { didSet { needsDisplay = true } }
    private let image: NSImage?
    private let cursor: NSCursor
    private let begin: () -> CGRect
    private let drag: (CGRect, CGPoint) -> Void
    private var startRect = CGRect.zero
    private var startPoint = CGPoint.zero

    init(symbol: String, cursor: NSCursor, tip: String, begin: @escaping () -> CGRect, drag: @escaping (CGRect, CGPoint) -> Void) {
        let style = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(style)
        self.cursor = cursor
        self.begin = begin
        self.drag = drag
        super.init(frame: .zero)
        toolTip = tip
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func mouseDown(with event: NSEvent) {
        startRect = begin()
        startPoint = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let point = NSEvent.mouseLocation
        drag(startRect, CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        if let image {
            image.draw(at: CGPoint(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2),
                       from: .zero, operation: .sourceOver, fraction: 1)
        }
    }
}
