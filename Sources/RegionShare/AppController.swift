import AppKit
import ServiceManagement

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let session = ShareSession()
    private let picker = RegionPicker()
    private var statusItem: NSStatusItem!
    private var hotKeys: HotKeys!
    private var lastHotKey = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        session.onChange = { [weak self] in self?.updateIcon() }
        session.onError = { [weak self] in self?.show($0) }
        updateIcon()
        hotKeys = HotKeys { [weak self] in self?.perform($0) }

        if CommandLine.arguments.contains("--start") {
            startSharing()
        } else if session.region == nil {
            chooseRegion()
        }
    }

    /// Opening the app again while it runs has no window to show, so offer the picker instead.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        chooseRegion()
        return false
    }

    private func updateIcon() {
        let (symbol, description) = if session.isPaused {
            ("pause.rectangle.fill", "Region Share, paused")
        } else if session.state != .idle {
            ("rectangle.inset.filled.badge.record", "Region Share, sharing")
        } else {
            ("rectangle.dashed", "Region Share")
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch session.state {
        case .idle:
            let start = add("Start Sharing", #selector(startSharing), to: menu, shortcut: .toggleSharing)
            start.isEnabled = session.region?.screen != nil
        case .starting:
            add("Starting…", nil, to: menu).isEnabled = false
        case .running:
            add("Stop Sharing", #selector(stopSharing), to: menu, shortcut: .toggleSharing)
            add(session.isPaused ? "Resume" : "Pause (Freeze Picture)", #selector(togglePause), to: menu, shortcut: .togglePause)
        }
        add("Choose Region…", #selector(chooseRegion), to: menu, shortcut: .chooseRegion).isEnabled = session.state != .starting
        add("Saved Regions", nil, to: menu).submenu = savedRegionsMenu()
        if let region = session.region {
            add("Region: \(Int(region.rect.width)) × \(Int(region.rect.height))", nil, to: menu).isEnabled = false
        }

        menu.addItem(.separator())
        let sizes = NSMenu()
        sizes.autoenablesItems = false
        for (index, size) in Settings.outputSizes.enumerated() {
            let item = add("\(Int(size.width)) × \(Int(size.height))", #selector(chooseOutputSize), to: sizes)
            item.tag = index
            item.state = size == Settings.outputSize ? .on : .off
        }
        add("Virtual Display Resolution", nil, to: menu).submenu = sizes
        add("Lock Region to 16:9", #selector(toggleAspect), to: menu).state = Settings.lockAspect ? .on : .off
        add("Show Pointer to Viewers", #selector(toggleCursor), to: menu).state = Settings.showsCursor ? .on : .off
        add("Show Region Outline", #selector(toggleFrame), to: menu).state = Settings.showsFrame ? .on : .off

        menu.addItem(.separator())
        // Read from macOS each time, since it can also be changed in System Settings.
        add("Open at Login", #selector(toggleOpenAtLogin), to: menu).state = switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .mixed
        default: .off
        }
        let quit = NSMenuItem(title: "Quit Region Share", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func savedRegionsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let saved = Settings.savedRegions
        for entry in saved {
            let item = add(entry.name, #selector(useSavedRegion), to: menu)
            item.representedObject = entry.name
            item.state = entry.region == session.region ? .on : .off
            if entry.region.screen == nil {
                item.isEnabled = false
                item.toolTip = "The display this region is on is not connected."
            } else {
                item.isEnabled = session.state != .starting
            }
        }
        if !saved.isEmpty { menu.addItem(.separator()) }
        add("Save Current Region…", #selector(saveRegion), to: menu).isEnabled = session.region != nil
        if !saved.isEmpty {
            let removal = NSMenu()
            removal.autoenablesItems = false
            for entry in saved {
                add(entry.name, #selector(removeSavedRegion), to: removal).representedObject = entry.name
            }
            add("Remove", nil, to: menu).submenu = removal
        }
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector?, to menu: NSMenu, shortcut: HotKeys.Command? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let shortcut, hotKeys.registered.contains(shortcut) {
            item.keyEquivalent = shortcut.key
            item.keyEquivalentModifierMask = HotKeys.modifiers
        }
        menu.addItem(item)
        return item
    }

    // MARK: Actions

    private func perform(_ command: HotKeys.Command) {
        // Ignore shortcuts behind an open alert, and a second trigger from the same key press.
        guard NSApp.modalWindow == nil, Date().timeIntervalSince(lastHotKey) > 0.25 else { return }
        lastHotKey = Date()
        switch command {
        case .toggleSharing:
            switch session.state {
            case .idle: session.region?.screen == nil ? chooseRegion() : startSharing()
            case .starting: break
            case .running: stopSharing()
            }
        case .togglePause: togglePause()
        case .chooseRegion: chooseRegion()
        }
    }

    @objc private func togglePause() {
        lastHotKey = Date()
        session.setPaused(!session.isPaused)
    }

    @objc private func startSharing() {
        guard hasPermission() else { return }
        session.start()
    }

    @objc private func stopSharing() { session.stop() }

    @objc private func chooseRegion() {
        guard session.state != .starting, hasPermission() else { return }
        let aspect = Settings.lockAspect ? Settings.outputSize.width / Settings.outputSize.height : nil
        picker.pick(excluding: session.displayID, aspect: aspect) { [weak self] region in
            guard let self, let region else { return }
            session.setRegion(region)
            session.start()
        }
    }

    /// Switches a running share to the region, or starts sharing it.
    @objc private func useSavedRegion(_ item: NSMenuItem) {
        guard session.state != .starting,
              var region = Settings.savedRegions.first(where: { $0.name == item.representedObject as? String })?.region,
              let screen = region.screen, hasPermission() else { return }
        region.fit(in: screen.frame.size)
        session.setRegion(region)
        session.start()
    }

    @objc private func saveRegion() {
        guard let region = session.region else { return }
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        let saved = Settings.savedRegions
        let unusedName = (1...saved.count + 1).lazy.map { "Region \($0)" }.first { name in !saved.contains { $0.name == name } }
        field.stringValue = saved.first { $0.region == region }?.name ?? unusedName ?? ""

        let alert = NSAlert()
        alert.messageText = "Save this region"
        alert.informativeText = "\(Int(region.rect.width)) × \(Int(region.rect.height)). Using an existing name replaces that region."
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { Settings.save(region, as: name) }
    }

    @objc private func removeSavedRegion(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        Settings.removeSavedRegion(named: name)
    }

    @objc private func chooseOutputSize(_ item: NSMenuItem) {
        Settings.outputSize = Settings.outputSizes[item.tag]
        session.applyOutputSize()
    }

    @objc private func toggleAspect() { Settings.lockAspect.toggle() }

    @objc private func toggleCursor() {
        Settings.showsCursor.toggle()
        session.refresh()
    }

    @objc private func toggleFrame() {
        Settings.showsFrame.toggle()
        session.refresh()
    }

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                // Turned off in System Settings, where only the user can turn it back on.
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            show(error, title: "Open at Login could not be changed")
        }
    }

    // MARK: Problems

    private func hasPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // The first request shows the system prompt and adds the app to the list in System Settings.
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Region Share needs Screen Recording permission"
        alert.informativeText = "Turn on Region Share in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen the app."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        return false
    }

    private func show(_ error: Error, title: String = "Region Share stopped") {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
