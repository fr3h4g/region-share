import ServiceManagement
import SwiftUI

/// State shared between the settings window and the rest of the app.
@MainActor
final class SettingsModel: ObservableObject {
    @Published private(set) var shortcuts = Settings.shortcuts
    @Published private(set) var savedRegions = Settings.savedRegions
    @Published private(set) var privateApps = Settings.privateApps
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var loginProblem: String?
    @Published private(set) var recording: String?
    @Published private(set) var shortcutProblem: String?

    /// Called when something about the running share changed.
    var onSharingChange: () -> Void = {}
    var onResolutionChange: () -> Void = {}
    /// Called when shortcuts must be registered again.
    var onShortcutsChange: () -> Void = {}
    /// Called with true while a key press is being recorded.
    var onRecording: (Bool) -> Void = { _ in }
    var isRegistered: (Shortcut) -> Bool = { _ in true }

    private var assign: ((Shortcut?) -> Void)?
    private var monitor: Any?

    func reload() {
        shortcuts = Settings.shortcuts
        savedRegions = Settings.savedRegions
        privateApps = Settings.privateApps
        loginStatus = SMAppService.mainApp.status
    }

    // MARK: Login

    func setOpenAtLogin(_ open: Bool) {
        loginProblem = nil
        do {
            if open {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Needing approval is reported as an error too, and has its own message.
            if SMAppService.mainApp.status != .requiresApproval { loginProblem = error.localizedDescription }
        }
        loginStatus = SMAppService.mainApp.status
    }

    // MARK: Shortcuts

    func setShortcut(_ shortcut: Shortcut?, for command: Command) {
        Settings.shortcuts[command.rawValue] = shortcut
        shortcutsChanged()
    }

    func setShortcut(_ shortcut: Shortcut?, forRegion name: String) {
        Settings.updateSavedRegion(named: name) { $0.shortcut = shortcut }
        shortcutsChanged()
    }

    func restoreDefaultShortcuts() {
        stopRecording()
        let defaults = Settings.defaultShortcuts
        // A default may meanwhile have been given to a saved region.
        for saved in Settings.savedRegions where saved.shortcut.map(defaults.values.contains) == true {
            Settings.updateSavedRegion(named: saved.name) { $0.shortcut = nil }
        }
        Settings.shortcuts = defaults
        shortcutsChanged()
    }

    private func shortcutsChanged() {
        reload()
        onShortcutsChange()
    }

    /// Captures the next key press for the field with this ID.
    func startRecording(_ id: String, assign: @escaping (Shortcut?) -> Void) {
        stopRecording()
        recording = id
        self.assign = assign
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
    }

    func stopRecording() {
        shortcutProblem = nil
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        assign = nil
        recording = nil
        onRecording(false)
    }

    private func record(_ event: NSEvent) {
        guard !event.isARepeat, let id = recording, let assign else { return }
        let shortcut = Shortcut(event: event)
        if shortcut.modifiers == 0, event.keyCode == 53 { return stopRecording() }
        if shortcut.modifiers == 0, event.keyCode == 51 || event.keyCode == 117 {
            stopRecording()
            return assign(nil)
        }
        if let problem = shortcut.problem {
            shortcutProblem = problem
        } else if let owner = owner(of: shortcut), owner.id != id {
            shortcutProblem = "\(shortcut.description) is already used for “\(owner.title)”."
        } else {
            stopRecording()
            assign(shortcut)
            if !isRegistered(shortcut) { shortcutProblem = "macOS did not accept \(shortcut.description)." }
        }
    }

    private func owner(of shortcut: Shortcut) -> (id: String, title: String)? {
        if let command = Command.allCases.first(where: { shortcuts[$0.rawValue] == shortcut }) {
            return (Self.fieldID(command), command.title)
        }
        return savedRegions.first { $0.shortcut == shortcut }.map { (Self.fieldID(region: $0.name), $0.name) }
    }

    static func fieldID(_ command: Command) -> String { "command:" + command.rawValue }
    static func fieldID(region name: String) -> String { "region:" + name }

    // MARK: Private apps

    /// Running apps that can still be added.
    var addableApps: [PrivateApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleURL.flatMap(PrivateApp.init) }
            .filter { app in !privateApps.contains { $0.bundleID == app.bundleID } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func addPrivateApp(_ app: PrivateApp) {
        guard !privateApps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        Settings.privateApps.append(app)
        reload()
        onSharingChange()
    }

    func removePrivateApp(_ app: PrivateApp) {
        Settings.privateApps.removeAll { $0.bundleID == app.bundleID }
        reload()
        onSharingChange()
    }

    func choosePrivateApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        panel.urls.compactMap(PrivateApp.init).forEach(addPrivateApp)
    }

    // MARK: Saved regions

    /// Returns false if the name is empty or taken.
    func renameRegion(_ name: String, to newName: String) -> Bool {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if newName == name { return true }
        guard !newName.isEmpty, !savedRegions.contains(where: { $0.name == newName }) else { return false }
        stopRecording()
        Settings.updateSavedRegion(named: name) { $0.name = newName }
        shortcutsChanged()
        return true
    }

    func removeRegion(_ name: String) {
        stopRecording()
        Settings.removeSavedRegion(named: name)
        shortcutsChanged()
    }
}

struct SettingsView: View {
    enum Tab { case general, shortcuts, regions, privateApps }

    @ObservedObject var model: SettingsModel
    @State var tab = Tab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            ShortcutSettings(model: model)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag(Tab.shortcuts)
            RegionSettings(model: model)
                .tabItem { Label("Saved Regions", systemImage: "rectangle.dashed") }.tag(Tab.regions)
            PrivateAppSettings(model: model)
                .tabItem { Label("Private Apps", systemImage: "eye.slash") }.tag(Tab.privateApps)
        }
        .padding(.top, 12)
        .frame(width: 520, height: 525)
        .onChange(of: tab) { model.stopRecording() }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("startOnLaunch") private var startOnLaunch = false
    @AppStorage("outputHeight") private var outputHeight = 1080
    @AppStorage("frameRate") private var frameRate = 60
    @AppStorage("lockAspect") private var lockAspect = true
    @AppStorage("lockRegion") private var lockRegion = false
    @AppStorage("showsCursor") private var showsCursor = true
    @AppStorage("showsFrame") private var showsFrame = true

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
                    set: { model.setOpenAtLogin($0) }))
                if model.loginStatus == .requiresApproval {
                    LabeledContent("Waiting for approval in System Settings") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let problem = model.loginProblem { Text(problem).foregroundStyle(.red) }
                Toggle("Start sharing the last region when the app opens", isOn: $startOnLaunch)
            }
            Section("What viewers see") {
                Picker("Virtual display resolution", selection: $outputHeight) {
                    ForEach(Settings.outputSizes, id: \.height) { size in
                        Text(verbatim: "\(Int(size.width)) × \(Int(size.height))").tag(Int(size.height))
                    }
                }
                .onChange(of: outputHeight) { model.onResolutionChange() }
                Picker("Frame rate", selection: $frameRate) {
                    ForEach(Settings.frameRates, id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
                }
                .onChange(of: frameRate) { model.onSharingChange() }
                Toggle("Show the pointer", isOn: $showsCursor)
                    .onChange(of: showsCursor) { model.onSharingChange() }
            }
            Section("On your screen") {
                Toggle("Show the region outline and handles", isOn: $showsFrame)
                    .onChange(of: showsFrame) { model.onSharingChange() }
                Toggle("Lock the region while sharing", isOn: $lockRegion)
                    .onChange(of: lockRegion) { model.onSharingChange() }
                Toggle("Keep regions at 16:9 to fill the viewers’ screen", isOn: $lockAspect)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(Command.allCases, id: \.self) { command in
                    LabeledContent(command.title) {
                        ShortcutField(model: model, id: SettingsModel.fieldID(command),
                                      shortcut: model.shortcuts[command.rawValue]) { model.setShortcut($0, for: command) }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    ShortcutHelp(model: model)
                    Text("Saved regions can have shortcuts too, on the Saved Regions tab.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Button("Restore Defaults") { model.restoreDefaultShortcuts() }
                    .disabled(model.shortcuts == Settings.defaultShortcuts)
            }
        }
        .formStyle(.grouped)
    }
}

private struct RegionSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if model.savedRegions.isEmpty {
            ContentUnavailableView("No Saved Regions", systemImage: "rectangle.dashed",
                                   description: Text("Choose a region, then pick Saved Regions › Save Current Region… in the menu."))
        } else {
            Form {
                Section {
                    ForEach(model.savedRegions, id: \.name) { RegionRow(model: model, saved: $0) }
                } footer: {
                    ShortcutHelp(model: model).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct PrivateAppSettings: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("autoPause") private var autoPause = true

    var body: some View {
        Form {
            Section {
                Toggle("Pause while a private app is in front", isOn: $autoPause)
                    .onChange(of: autoPause) { model.onSharingChange() }
            } footer: {
                Text("Sharing resumes when you switch to another app.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                ForEach(model.privateApps, id: \.bundleID) { app in
                    HStack {
                        Image(nsImage: app.icon).resizable().frame(width: 24, height: 24)
                        Text(app.name)
                        Spacer()
                        Button("Remove \(app.name)", systemImage: "trash", role: .destructive) { model.removePrivateApp(app) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                Menu("Add App") {
                    ForEach(model.addableApps, id: \.bundleID) { app in
                        Button(app.name) { model.addPrivateApp(app) }
                    }
                    Divider()
                    Button("Other…") { model.choosePrivateApps() }
                }
                .fixedSize()
            } header: {
                Text("Private apps")
            } footer: {
                Text("Viewers never see these apps’ windows, even when sharing is not paused. They see what is behind them instead.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

private struct RegionRow: View {
    @ObservedObject var model: SettingsModel
    let saved: SavedRegion
    @State private var name: String
    @FocusState private var isEditing: Bool

    init(model: SettingsModel, saved: SavedRegion) {
        self.model = model
        self.saved = saved
        _name = State(initialValue: saved.name)
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $name)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .focused($isEditing)
                    .onSubmit(rename)
                    .onChange(of: isEditing) { if !isEditing { rename() } }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            ShortcutField(model: model, id: SettingsModel.fieldID(region: saved.name),
                          shortcut: saved.shortcut) { model.setShortcut($0, forRegion: saved.name) }
            Button("Delete \(saved.name)", systemImage: "trash", role: .destructive) { model.removeRegion(saved.name) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private var detail: String {
        "\(Int(saved.region.rect.width)) × \(Int(saved.region.rect.height)) on "
            + (saved.region.screen?.localizedName ?? "a disconnected display")
    }

    private func rename() {
        if !model.renameRegion(saved.name, to: name) {
            NSSound.beep()
            name = saved.name
        }
    }
}

private struct ShortcutHelp: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let problem = model.shortcutProblem {
            Text(problem).foregroundStyle(.red)
        } else if model.recording != nil {
            Text("Press the new shortcut. Esc cancels, Delete removes it.")
        } else {
            Text("Click a shortcut to change it. Shortcuts work from any app.")
        }
    }
}

/// Shows a shortcut, and records a new one when clicked.
private struct ShortcutField: View {
    @ObservedObject var model: SettingsModel
    let id: String
    let shortcut: Shortcut?
    let assign: (Shortcut?) -> Void

    var body: some View {
        let isRecording = model.recording == id
        Button {
            isRecording ? model.stopRecording() : model.startRecording(id, assign: assign)
        } label: {
            Text(isRecording ? "Type shortcut…" : shortcut?.description ?? "None")
                .foregroundStyle(isRecording ? Color.accentColor : shortcut == nil ? Color.secondary : Color.primary)
                .frame(width: 110)
        }
        .accessibilityLabel(shortcut.map { "Shortcut \($0.description)" } ?? "No shortcut")
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private(set) var window: NSWindow?

    func show(tab: SettingsView.Tab = .general) {
        model.reload()
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, tab: tab)))
            window.title = "Region Share Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // The login item can change in System Settings while the window is in the background.
    func windowDidBecomeKey(_ notification: Notification) { model.reload() }
    func windowDidResignKey(_ notification: Notification) { model.stopRecording() }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
        // Ends editing, so a name being typed is kept.
        window?.makeFirstResponder(nil)
    }
}
