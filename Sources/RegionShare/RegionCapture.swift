import AVFoundation
import ScreenCaptureKit

/// Streams a region of a display into a layer.
final class RegionCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Source: Equatable {
        var displayID: CGDirectDisplayID
        var rect: CGRect
        var scale: CGFloat
        var outputSize: CGSize
        var showsCursor: Bool
        var frameRate: Int
        /// Bundle IDs of apps to leave out of the picture.
        var hiddenApps: Set<String>
    }

    let layer = AVSampleBufferDisplayLayer()
    /// Called on the main queue when the stream ends without `stop()` having been called.
    var onUnexpectedStop: ((Error) -> Void)?

    private let queue = DispatchQueue(label: "RegionCapture.frames", qos: .userInteractive)
    // Both are used only on `queue`.
    private var isPaused = false
    private var heldBuffer: CMSampleBuffer?
    @MainActor private var stream: SCStream?
    /// What the current filter was built from.
    @MainActor private var filtered: FilterKey?

    private struct FilterKey: Equatable {
        var displayID: CGDirectDisplayID
        var hiddenProcesses: Set<pid_t>
    }

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = .black
    }

    /// Starts the stream, or changes it in place if it is already running.
    ///
    /// ScreenCaptureKit hides running processes rather than bundle IDs, so the filter has to be
    /// rebuilt with `recheckApps` after a hidden app may have been started.
    @MainActor
    func show(_ source: Source, recheckApps: Bool) async throws {
        if let stream {
            if recheckApps || filtered?.displayID != source.displayID {
                let (filter, key) = try await filter(for: source)
                if key != filtered {
                    try await stream.updateContentFilter(filter)
                    filtered = key
                    // A frame held back during a pause may show an app that is hidden from now on.
                    queue.sync { heldBuffer = nil }
                }
            }
            try await stream.updateConfiguration(configuration(for: source))
            return
        }
        let (filter, key) = try await filter(for: source)
        let stream = SCStream(filter: filter, configuration: configuration(for: source), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        filtered = key
    }

    /// Freezes the picture. Once this returns, no newer frame reaches the layer until resumed.
    func setPaused(_ paused: Bool) {
        queue.sync {
            isPaused = paused
            // A still screen sends no new frame on resume, so show the latest one held back.
            if !paused, let heldBuffer { display(heldBuffer) }
            heldBuffer = nil
        }
    }

    @MainActor
    func stop() async {
        if let stream {
            self.stream = nil
            try? await stream.stopCapture()
        }
        // Drop the held frame unseen: it may show what the pause was hiding.
        queue.sync {
            heldBuffer = nil
            isPaused = false
        }
        await layer.sampleBufferRenderer.flush(removingDisplayedImage: true)
    }

    /// Everything on the display except the hidden apps and this app's own frame and handles.
    private func filter(for source: Source) async throws -> (SCContentFilter, FilterKey) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == source.displayID }) else {
            throw AppError("The display containing the region is no longer available.")
        }
        let hidden = content.applications.filter {
            $0.processID == getpid() || source.hiddenApps.contains($0.bundleIdentifier)
        }
        return (SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: []),
                FilterKey(displayID: source.displayID, hiddenProcesses: Set(hidden.map(\.processID))))
    }

    private func configuration(for source: Source) -> SCStreamConfiguration {
        // Capture at native resolution, but never larger than the virtual display can show.
        let native = CGSize(width: source.rect.width * source.scale, height: source.rect.height * source.scale)
        let shrink = min(1, source.outputSize.width / native.width, source.outputSize.height / native.height)

        let config = SCStreamConfiguration()
        config.sourceRect = source.rect
        config.width = Int((native.width * shrink).rounded())
        config.height = Int((native.height * shrink).rounded())
        config.scalesToFit = true
        config.showsCursor = source.showsCursor
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(source.frameRate))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        return config
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.imageBuffer != nil,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary],
              let first = attachments.first,
              let status = first[SCStreamFrameInfo.status] as? Int, status == SCFrameStatus.complete.rawValue
        else { return }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true

        if isPaused { heldBuffer = buffer } else { display(buffer) }
    }

    private func display(_ buffer: CMSampleBuffer) {
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.stream === stream else { return }
                self.stream = nil
                self.onUnexpectedStop?(error)
            }
        }
    }
}
