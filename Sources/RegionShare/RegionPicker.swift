import AppKit

/// Dims every screen and lets the user drag out a region.
@MainActor
final class RegionPicker {
    private var windows: [NSWindow] = []
    private var completion: ((Region?) -> Void)?

    var isActive: Bool { !windows.isEmpty }

    func pick(excluding excluded: CGDirectDisplayID?, aspect: CGFloat?, completion: @escaping (Region?) -> Void) {
        guard !isActive else { return }
        self.completion = completion
        for screen in NSScreen.screens where screen.displayID != excluded {
            let window = PickerWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.animationBehavior = .none
            let view = PickerView(aspect: aspect) { [weak self] rect in
                self?.finish(rect.map { Region(cocoaRect: window.convertToScreen($0), on: screen) })
            }
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            window.makeFirstResponder(view)
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
        let pointer = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(pointer) } ?? windows.first)?.makeKey()
    }

    func cancel() { finish(nil) }

    private func finish(_ region: Region?) {
        guard isActive else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        let completion = completion
        self.completion = nil
        completion?(region)
    }
}

private final class PickerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class PickerView: NSView {
    private let aspect: CGFloat?
    private let done: (CGRect?) -> Void
    private var start: CGPoint?
    private var selection: CGRect?

    init(aspect: CGFloat?, done: @escaping (CGRect?) -> Void) {
        self.aspect = aspect
        self.done = done
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { done(nil) } else { super.keyDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) { done(nil) }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        selection = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        let right = point.x >= start.x, up = point.y >= start.y
        var width = abs(point.x - start.x), height = abs(point.y - start.y)
        width = min(width, right ? bounds.maxX - start.x : start.x)
        height = min(height, up ? bounds.maxY - start.y : start.y)
        if let aspect {
            // Follow the longer drag direction, then shrink to whatever fits on the screen.
            let maxWidth = right ? bounds.maxX - start.x : start.x
            let maxHeight = up ? bounds.maxY - start.y : start.y
            width = min(max(width, height * aspect), maxWidth, maxHeight * aspect)
            height = width / aspect
        }
        selection = CGRect(x: right ? start.x : start.x - width, y: up ? start.y : start.y - height,
                           width: width, height: height)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // Treat a click or tiny drag as a slip and let the user try again.
        guard let selection, selection.width >= Region.minimumSize.width, selection.height >= Region.minimumSize.height else {
            start = nil
            selection = nil
            needsDisplay = true
            return
        }
        done(selection)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()
        guard let selection else {
            drawLabel("Drag to choose the region to share  ·  Esc to cancel", centeredAt: CGPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        // Nearly clear rather than clear, so the window keeps receiving the drag.
        NSColor.black.withAlphaComponent(0.01).setFill()
        selection.fill(using: .copy)
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        border.stroke()
        drawLabel("\(Int(selection.width)) × \(Int(selection.height))", centeredAt: CGPoint(x: selection.midX, y: selection.midY))
    }

    private func drawLabel(_ text: String, centeredAt center: CGPoint) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = string.size()
        let box = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box.insetBy(dx: -12, dy: -7), xRadius: 8, yRadius: 8).fill()
        string.draw(in: box)
    }
}
