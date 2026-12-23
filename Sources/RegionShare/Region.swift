import AppKit

/// Part of a display, in points, measured from that display's top-left corner.
struct Region: Codable, Equatable {
    static let minimumSize = CGSize(width: 160, height: 90)

    var displayUUID: String
    var rect: CGRect

    init(displayUUID: String, rect: CGRect) {
        self.displayUUID = displayUUID
        self.rect = rect
    }

    /// Creates a region from a rectangle in AppKit's global, bottom-left based coordinates.
    init(cocoaRect: CGRect, on screen: NSScreen) {
        displayUUID = screen.uuid
        rect = CGRect(x: cocoaRect.minX - screen.frame.minX, y: screen.frame.maxY - cocoaRect.maxY,
                      width: cocoaRect.width, height: cocoaRect.height)
        fit(in: screen.frame.size)
    }

    var screen: NSScreen? { NSScreen.screens.first { $0.uuid == displayUUID } }

    func cocoaRect(on screen: NSScreen) -> CGRect {
        CGRect(x: screen.frame.minX + rect.minX, y: screen.frame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// Snaps to whole points and keeps the region inside its display.
    mutating func fit(in size: CGSize) {
        let width = min(max(rect.width.rounded(), Self.minimumSize.width), size.width)
        let height = min(max(rect.height.rounded(), Self.minimumSize.height), size.height)
        rect = CGRect(x: min(max(rect.minX.rounded(), 0), size.width - width),
                      y: min(max(rect.minY.rounded(), 0), size.height - height),
                      width: width, height: height)
    }
}

struct SavedRegion: Codable, Equatable {
    var name: String
    var region: Region
    var shortcut: Shortcut?
}

extension NSScreen {
    /// Stable across restarts and reconnects, unlike the display ID.
    var uuid: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "\(displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
