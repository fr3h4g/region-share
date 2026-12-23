import AppKit
import UniformTypeIdentifiers

/// An app whose windows viewers must never see.
struct PrivateApp: Codable, Equatable {
    var bundleID: String
    var name: String

    init?(url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { return nil }
        self.bundleID = bundleID
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var icon: NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Reports which app is in front and which apps are starting.
@MainActor
final class AppWatcher {
    /// Called when the front app changes, or an app starts or finishes starting.
    var onChange: (() -> Void)?

    private var frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    private var launching: [String: Int] = [:]

    init() {
        observe(NSWorkspace.didActivateApplicationNotification) { watcher, id in
            watcher.frontID = id
            watcher.onChange?()
        }
        // A starting app can show its window just before it is reported as being in front.
        observe(NSWorkspace.willLaunchApplicationNotification) { watcher, id in
            guard let id else { return }
            watcher.launching[id, default: 0] += 1
            watcher.onChange?()
            Task {
                try? await Task.sleep(for: .seconds(3))
                watcher.launching[id, default: 1] -= 1
                watcher.onChange?()
            }
        }
    }

    /// The app that is in front or starting, if it is one of these.
    func active(among apps: [PrivateApp]) -> PrivateApp? {
        apps.first { $0.bundleID == frontID || launching[$0.bundleID, default: 0] > 0 }
    }

    private func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (AppWatcher, String?) -> Void) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self { handler(self, id) }
            }
        }
    }
}
