import AppKit

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let session = ShareSession()
    private let picker = RegionPicker()
    private static let requestPermissionArgument = "--request-permission"

    private var statusItem: NSStatusItem!
    private let hotKeys = HotKeys()
    private let settings = SettingsWindow()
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
        installMainMenu()

        let model = settings.model
        model.onSharingChange = { [weak self] in self?.session.settingsChanged() }
        model.onResolutionChange = { [weak self] in self?.session.applyOutputSize() }
        model.onShortcutsChange = { [weak self] in self?.registerShortcuts() }
        model.onRecording = { [weak self] in self?.hotKeys.isSuspended = $0 }
        model.isRegistered = { [weak self] in self?.hotKeys.isRegistered($0) ?? false }
        registerShortcuts()

        if CommandLine.arguments.contains(Self.requestPermissionArgument) {
            // macOS shows its own prompt, and offers to reopen the app once allowed.
            CGRequestScreenCaptureAccess()
        } else if session.region != nil, Settings.startOnLaunch || CommandLine.arguments.contains("--start") {
            startSharing()
        } else if session.region == nil {
            chooseRegion()
        }
    }

    /// Opening the app again while it runs, for example from Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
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
            let start = add("Start Sharing", #selector(startSharing), to: menu, shortcut: Settings.shortcuts[Command.toggleSharing.rawValue])
            start.isEnabled = session.region?.screen != nil
        case .starting:
            add("Starting…", nil, to: menu).isEnabled = false
        case .running:
            if let app = session.autoPausedFor {
                add("Paused while \(app.name) is in front", nil, to: menu).isEnabled = false
            }
            add("Stop Sharing", #selector(stopSharing), to: menu, shortcut: Settings.shortcuts[Command.toggleSharing.rawValue])
            add(session.isPaused ? "Resume" : "Pause (Freeze Picture)", #selector(togglePause), to: menu, shortcut: Settings.shortcuts[Command.togglePause.rawValue])
        }
        add("Choose Region…", #selector(chooseRegion), to: menu, shortcut: Settings.shortcuts[Command.chooseRegion.rawValue]).isEnabled = canChangeRegion
        add("Lock Region While Sharing", #selector(toggleLock), to: menu).state = Settings.lockRegion ? .on : .off
        add("Saved Regions", nil, to: menu).submenu = savedRegionsMenu()
        if let region = session.region {
            add("Region: \(Int(region.rect.width)) × \(Int(region.rect.height))", nil, to: menu).isEnabled = false
        }

        menu.addItem(.separator())
        let settings = add("Settings…", #selector(openSettings), to: menu)
        settings.keyEquivalent = ","
        let quit = NSMenuItem(title: "Quit Region Share", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func savedRegionsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let saved = Settings.savedRegions
        for entry in saved {
            let item = add(entry.name, #selector(pickSavedRegion), to: menu, shortcut: entry.shortcut)
            item.representedObject = entry.name
            item.state = entry.region == session.region ? .on : .off
            if entry.region.screen == nil {
                item.isEnabled = false
                item.toolTip = "The display this region is on is not connected."
            } else {
                item.isEnabled = canChangeRegion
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
    private func add(_ title: String, _ action: Selector?, to menu: NSMenu, shortcut: Shortcut? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let shortcut, hotKeys.isRegistered(shortcut) {
            item.keyEquivalent = shortcut.character
            item.keyEquivalentModifierMask = shortcut.modifierFlags
        }
        menu.addItem(item)
        return item
    }

    // MARK: Actions

    private var canChangeRegion: Bool { session.state != .starting && !session.isRegionLocked }

    @objc private func toggleLock() {
        Settings.lockRegion.toggle()
        session.refresh()
    }

    private func registerShortcuts() {
        var bindings: [Shortcut: HotKeys.Action] = [:]
        for saved in Settings.savedRegions {
            guard let shortcut = saved.shortcut else { continue }
            bindings[shortcut] = { [weak self] in self?.fromHotKey { $0.useSavedRegion(named: saved.name) } }
        }
        for command in Command.allCases {
            guard let shortcut = Settings.shortcuts[command.rawValue] else { continue }
            bindings[shortcut] = { [weak self] in self?.fromHotKey { $0.perform(command) } }
        }
        hotKeys.update(bindings)
    }

    /// Ignores shortcuts behind an open alert, and a second trigger from the same key press.
    private func fromHotKey(_ action: (AppController) -> Void) {
        guard NSApp.modalWindow == nil, Date().timeIntervalSince(lastHotKey) > 0.25 else { return }
        lastHotKey = Date()
        action(self)
    }

    private func perform(_ command: Command) {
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
        guard canChangeRegion else { return NSSound.beep() }
        guard hasPermission() else { return }
        let aspect = Settings.lockAspect ? Settings.outputSize.width / Settings.outputSize.height : nil
        picker.pick(excluding: session.displayID, aspect: aspect) { [weak self] region in
            guard let self, let region else { return }
            session.setRegion(region)
            session.start()
        }
    }

    /// Switches a running share to the region, or starts sharing it.
    private func useSavedRegion(named name: String) {
        guard canChangeRegion else { return NSSound.beep() }
        guard var region = Settings.savedRegions.first(where: { $0.name == name })?.region,
              let screen = region.screen, hasPermission() else { return }
        region.fit(in: screen.frame.size)
        session.setRegion(region)
        session.start()
    }

    @objc private func pickSavedRegion(_ item: NSMenuItem) {
        if let name = item.representedObject as? String { useSavedRegion(named: name) }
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
        guard !name.isEmpty else { return }
        Settings.save(region, as: name)
        settings.model.reload()
    }

    @objc private func removeSavedRegion(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        settings.model.removeRegion(name)
    }

    @objc private func openSettings() { settings.show() }

    /// Never visible for a menu bar app, but it makes ⌘C, ⌘V, ⌘W and so on work in its windows.
    private func installMainMenu() {
        let app = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window")
        app.addItem(withTitle: "Quit Region Share", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")

        let main = NSMenu()
        for submenu in [app, edit, window] { main.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu }
        NSApp.mainMenu = main
    }

    // MARK: Problems

    private func hasPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Choosing a region takes permission, so with a saved one it was given earlier.
        if session.region != nil {
            askToResetPermission()
        } else {
            askForPermission()
        }
        return false
    }

    private func askForPermission() {
        // The first request shows the system prompt and adds the app to the list in System Settings.
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "Region Share needs Screen Recording permission"
        alert.informativeText = "Turn on Region Share in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen the app."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openPermissionSettings() }
    }

    /// Without a Developer ID, every version is a different app to macOS. The permission of the
    /// previous version then stays in System Settings, switched on but without effect.
    private func askToResetPermission() {
        let alert = NSAlert()
        alert.messageText = "Region Share needs Screen Recording permission again"
        alert.informativeText = "This happens after an update, even if the switch in System Settings is still on: it belongs to the previous version.\n\nReset clears the old permission and reopens the app, so macOS can ask again."
        alert.addButton(withTitle: "Reset and Reopen")
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: resetPermission()
        case .alertSecondButtonReturn: openPermissionSettings()
        default: break
        }
    }

    private func resetPermission() {
        let tccutil = Process()
        tccutil.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tccutil.arguments = ["reset", "ScreenCapture", Bundle.main.bundleIdentifier ?? ""]
        do {
            try tccutil.run()
            tccutil.waitUntilExit()
            guard tccutil.terminationStatus == 0 else { throw AppError("tccutil returned \(tccutil.terminationStatus)") }
        } catch {
            let alert = NSAlert()
            alert.messageText = "The old permission could not be cleared"
            alert.informativeText = "In System Settings, select Region Share in the Screen & System Audio Recording list, remove it with the – button, and open the app again."
            alert.addButton(withTitle: "Open System Settings")
            alert.runModal()
            return openPermissionSettings()
        }

        // macOS only asks once per launch, so the request has to come from a new one.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [Self.requestPermissionArgument]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error { NSAlert(error: error).runModal() } else { NSApp.terminate(nil) }
            }
        }
    }

    private func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    private func show(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Region Share stopped"
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
