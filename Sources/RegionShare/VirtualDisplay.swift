import AppKit
import CVirtualDisplay

/// A monitor that exists only in software. It disappears when this object is released.
@MainActor
final class VirtualDisplay {
    static let name = "Region Share"

    private let display: CGVirtualDisplay
    var id: CGDirectDisplayID { display.displayID }

    init() throws {
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.name = Self.name
        descriptor.vendorID = 0x5253
        descriptor.productID = 0x0001
        descriptor.serialNum = 1
        descriptor.maxPixelsWide = 3840
        descriptor.maxPixelsHigh = 2160
        descriptor.sizeInMillimeters = CGSize(width: 598, height: 336)
        descriptor.redPrimary = CGPoint(x: 0.640, y: 0.330)
        descriptor.greenPrimary = CGPoint(x: 0.300, y: 0.600)
        descriptor.bluePrimary = CGPoint(x: 0.150, y: 0.060)
        descriptor.whitePoint = CGPoint(x: 0.3127, y: 0.3290)
        descriptor.queue = .main

        guard let display = CGVirtualDisplay(descriptor: descriptor), display.displayID != 0 else {
            throw AppError("macOS refused to create the virtual display.")
        }
        self.display = display

        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 0
        settings.modes = Settings.outputSizes.map {
            CGVirtualDisplayMode(width: UInt32($0.width), height: UInt32($0.height), refreshRate: 60)
        }
        guard display.apply(settings) else {
            throw AppError("macOS refused to configure the virtual display.")
        }
    }

    /// Switches resolution and waits until AppKit lists the screen at that size.
    ///
    /// The mode has to be selected explicitly: macOS otherwise restores whichever one it
    /// remembers for this display. A new display also takes a moment to list its modes.
    @discardableResult
    func select(size: CGSize) async throws -> NSScreen {
        for attempt in 0..<100 {
            if let screen = NSScreen.with(id: id), screen.frame.size == size { return screen }
            if attempt % 10 == 0 { setMode(size: size) }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AppError("The virtual display did not become available at \(Int(size.width)) × \(Int(size.height)).")
    }

    private func setMode(size: CGSize) {
        let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] ?? []
        guard let mode = modes.first(where: {
            $0.width == Int(size.width) && $0.height == Int(size.height) && $0.pixelWidth == $0.width
        }) else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
        CGCompleteDisplayConfiguration(config, .forAppOnly)
    }

    /// Puts the display diagonally off the bottom-right corner, where it touches the other
    /// screens at a single point, so the pointer does not wander onto it.
    func moveOutOfTheWay() {
        let others = NSScreen.screens.map(\.displayID).filter { $0 != id }.map(CGDisplayBounds)
        guard let rightmost = others.max(by: { $0.maxX < $1.maxX }) else { return }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        CGConfigureDisplayMirrorOfDisplay(config, id, kCGNullDirectDisplay)
        CGConfigureDisplayOrigin(config, id, Int32(rightmost.maxX), Int32(rightmost.maxY))
        CGCompleteDisplayConfiguration(config, .forAppOnly)
    }
}

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func with(id: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == id }
    }
}
