import AppKit
import ScreenCaptureKit

/// Owns the virtual display and keeps it showing the chosen region.
@MainActor
final class ShareSession {
    enum State { case idle, starting, running }

    private(set) var state = State.idle { didSet { onChange?() } }
    /// Whether viewers see a frozen picture, for either reason below.
    var isPaused: Bool { isPausedByUser || autoPausedFor != nil }
    /// The private app that caused an automatic pause.
    private(set) var autoPausedFor: PrivateApp?
    private var isPausedByUser = false
    /// Set when the user resumes while a private app is still in front.
    private var resumedDespite: PrivateApp?
    private(set) var region: Region? = Settings.region
    var onChange: (() -> Void)?
    var onError: ((Error) -> Void)?

    var displayID: CGDirectDisplayID? { display?.id }
    /// True while sharing with the lock on. A region can always be chosen before sharing starts.
    var isRegionLocked: Bool { state != .idle && Settings.lockRegion }

    private var display: VirtualDisplay?
    private let capture = RegionCapture()
    private lazy var mirror = MirrorWindow(layer: capture.layer)
    private let frame = RegionFrame()
    private var shown: RegionCapture.Source?
    private let watcher = AppWatcher()
    private var isUpdating = false
    private var needsAppCheck = false
    private var failureWhileStarting: Error?

    init() {
        frame.onMove = { [weak self] in self?.moveRegion(to: $0) }
        frame.onResize = { [weak self] in self?.resizeRegion(to: $0) }
        watcher.onChange = { [weak self] in self?.updateAutoPause() }
        capture.onUnexpectedStop = { [weak self] in self?.captureStopped($0) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    // MARK: Start and stop

    func start() {
        guard state == .idle, let source = currentSource() else { return }
        state = .starting
        failureWhileStarting = nil
        Task {
            do {
                // The outline must be on screen first for the filter to recognise and exclude this app.
                updateFrame()
                // Capture starts before the virtual display exists because ScreenCaptureKit stalls
                // for several seconds after a display is added. A running stream is unaffected.
                try await capture.show(source, recheckApps: true)
                shown = source

                let size = Settings.outputSize
                let display = try VirtualDisplay()
                self.display = display
                try await display.select(size: size)
                display.moveOutOfTheWay()
                try await Task.sleep(for: .milliseconds(300))
                mirror.cover(try await display.select(size: size))
                if let failureWhileStarting { throw failureWhileStarting }
                state = .running
                updateAutoPause()
                refresh()
            } catch {
                await tearDown()
                onError?(error)
            }
        }
    }

    func stop() {
        guard state == .running else { return }
        Task { await tearDown() }
    }

    /// Freezes what viewers see, for as long as something private is on screen.
    func setPaused(_ paused: Bool) {
        guard state == .running, paused != isPaused else { return }
        isPausedByUser = paused
        if !paused {
            resumedDespite = autoPausedFor
            autoPausedFor = nil
            needsAppCheck = true
        }
        applyPause()
        refresh()
    }

    private func applyPause() {
        capture.setPaused(isPaused)
        frame.isPaused = isPaused
        onChange?()
    }

    /// Pauses at once when a private app comes to the front. Resuming waits until the capture
    /// is known to leave that app out, since its window may still be on screen.
    private func updateAutoPause() {
        guard state == .running else { return }
        let active = Settings.autoPause ? watcher.active(among: Settings.privateApps) : nil
        if active != resumedDespite { resumedDespite = nil }
        if let active, active != resumedDespite {
            guard active != autoPausedFor else { return }
            autoPausedFor = active
            applyPause()
            needsAppCheck = true
            refresh()
        } else if autoPausedFor != nil {
            needsAppCheck = true
            refresh()
        }
    }

    private func finishAutoPause() {
        guard state == .running, autoPausedFor != nil,
              !Settings.autoPause || watcher.active(among: Settings.privateApps) == nil else { return }
        autoPausedFor = nil
        applyPause()
    }

    private func tearDown() async {
        await capture.stop()
        frame.isPaused = false
        isPausedByUser = false
        autoPausedFor = nil
        resumedDespite = nil
        needsAppCheck = false
        frame.hide()
        mirror.orderOut(nil)
        display = nil
        shown = nil
        state = .idle
    }

    // MARK: Changing what is shown

    func setRegion(_ region: Region) {
        self.region = region
        Settings.region = region
        refresh()
        onChange?()
    }

    func settingsChanged() {
        needsAppCheck = true
        updateAutoPause()
        refresh()
    }

    /// Applies the current region and settings to a running session.
    func refresh() {
        guard state == .running else { return }
        updateFrame()
        guard !isUpdating else { return }
        isUpdating = true
        // Dragging produces changes faster than the stream accepts them, so apply only the latest.
        Task {
            defer { isUpdating = false }
            while state == .running, let source = currentSource(), source != shown || needsAppCheck {
                let recheckApps = needsAppCheck
                needsAppCheck = false
                do {
                    try await capture.show(source, recheckApps: recheckApps)
                    shown = source
                } catch {
                    guard state == .running else { return }
                    await tearDown()
                    onError?(error)
                }
            }
            finishAutoPause()
        }
    }

    func applyOutputSize() {
        guard state == .running, let display else { return }
        Task {
            do {
                // The resulting screen change notification resizes the mirror window.
                try await display.select(size: Settings.outputSize)
                guard state == .running else { return }
                display.moveOutOfTheWay()
                refresh()
            } catch {
                guard state == .running else { return }
                await tearDown()
                onError?(error)
            }
        }
    }

    private func moveRegion(to rect: CGRect) {
        guard !isRegionLocked else { return }
        // Follow the pointer onto another screen.
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.displayID != displayID && $0.frame.contains(pointer) } ?? region?.screen
        guard let screen else { return }
        setRegion(Region(cocoaRect: rect, on: screen))
    }

    private func resizeRegion(to rect: CGRect) {
        guard !isRegionLocked, let screen = region?.screen else { return }
        var width = min(rect.width, screen.frame.maxX - rect.minX)
        var height = min(rect.height, rect.maxY - screen.frame.minY)
        if Settings.lockAspect {
            let aspect = Settings.outputSize.width / Settings.outputSize.height
            width = min(width, height * aspect)
            height = width / aspect
        }
        setRegion(Region(cocoaRect: CGRect(x: rect.minX, y: rect.maxY - height, width: width, height: height), on: screen))
    }

    private func currentSource() -> RegionCapture.Source? {
        guard let region, let screen = region.screen else { return nil }
        return .init(displayID: screen.displayID, rect: region.rect, scale: screen.backingScaleFactor,
                     outputSize: Settings.outputSize, showsCursor: Settings.showsCursor, frameRate: Settings.frameRate,
                     hiddenApps: Set(Settings.privateApps.map(\.bundleID)))
    }

    private func updateFrame() {
        if Settings.showsFrame, let region, let screen = region.screen {
            frame.show(around: region.cocoaRect(on: screen), on: screen, showsHandles: !isRegionLocked)
        } else {
            frame.hide()
        }
    }

    // MARK: Events

    private func screensChanged() {
        guard state == .running, let display else { return }
        if let screen = NSScreen.with(id: display.id) { mirror.cover(screen) }
        guard var region, let screen = region.screen else {
            Task {
                await tearDown()
                onError?(AppError("Sharing stopped because the display containing the region was disconnected."))
            }
            return
        }
        region.fit(in: screen.frame.size)
        if region != self.region { setRegion(region) } else { refresh() }
    }

    private func captureStopped(_ error: Error) {
        if state == .starting { failureWhileStarting = error }
        guard state == .running else { return }
        let stoppedByUser = (error as? SCStreamError)?.code == .userStopped
        Task {
            await tearDown()
            if !stoppedByUser { onError?(error) }
        }
    }
}
