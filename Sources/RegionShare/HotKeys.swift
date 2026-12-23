import AppKit
import Carbon.HIToolbox

/// A key combination, identified by physical key so it works in any keyboard layout.
struct Shortcut: Codable, Hashable {
    var keyCode: UInt32
    /// Carbon modifier flags.
    var modifiers: UInt32
    /// What the key types without modifiers, for display.
    var character: String

    init(keyCode: Int, modifiers: Int, character: String) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
        self.character = character
    }

    init(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        self.init(keyCode: Int(event.keyCode), modifiers: modifiers,
                  character: Self.specialKeys[Int(event.keyCode)]?.character
                      ?? event.characters(byApplyingModifiers: [])?.lowercased() ?? "")
    }

    // The character is only a label, so it does not take part in comparisons.
    static func == (a: Self, b: Self) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }
    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if has(controlKey) { flags.insert(.control) }
        if has(optionKey) { flags.insert(.option) }
        if has(shiftKey) { flags.insert(.shift) }
        if has(cmdKey) { flags.insert(.command) }
        return flags
    }

    var description: String {
        (has(controlKey) ? "⌃" : "") + (has(optionKey) ? "⌥" : "") + (has(shiftKey) ? "⇧" : "") + (has(cmdKey) ? "⌘" : "") + keyLabel
    }

    /// Why this combination is a poor system-wide shortcut, if it is.
    var problem: String? {
        let count = [controlKey, optionKey, shiftKey, cmdKey].filter(has).count
        if !isFunctionKey, count < 2 || !(has(controlKey) || has(cmdKey)) {
            return "Use at least two of ⌃ ⌥ ⇧ ⌘, including ⌃ or ⌘."
        }
        return isUsedByMacOS ? "\(description) is already used by macOS." : nil
    }

    private func has(_ flag: Int) -> Bool { modifiers & UInt32(flag) != 0 }

    private var isFunctionKey: Bool { Self.functionKeys.contains(Int(keyCode)) }

    private var keyLabel: String {
        Self.specialKeys[Int(keyCode)]?.label ?? (character.isEmpty ? "Key \(keyCode)" : character.uppercased())
    }

    /// F1 to F20, in order.
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    /// Keys that do not type a visible character: how to show them, and what menus call them.
    private static let specialKeys: [Int: (label: String, character: String)] = {
        func character(_ code: Int) -> String { String(UnicodeScalar(UInt16(code))!) }
        var keys: [Int: (label: String, character: String)] = [
            kVK_Space: ("Space", " "),
            kVK_Return: ("↩", "\r"),
            kVK_ANSI_KeypadEnter: ("⌅", "\u{3}"),
            kVK_Tab: ("⇥", "\t"),
            kVK_Escape: ("⎋", "\u{1b}"),
            kVK_Delete: ("⌫", "\u{8}"),
            kVK_ForwardDelete: ("⌦", character(NSDeleteFunctionKey)),
            kVK_LeftArrow: ("←", character(NSLeftArrowFunctionKey)),
            kVK_RightArrow: ("→", character(NSRightArrowFunctionKey)),
            kVK_UpArrow: ("↑", character(NSUpArrowFunctionKey)),
            kVK_DownArrow: ("↓", character(NSDownArrowFunctionKey)),
            kVK_Home: ("↖", character(NSHomeFunctionKey)),
            kVK_End: ("↘", character(NSEndFunctionKey)),
            kVK_PageUp: ("⇞", character(NSPageUpFunctionKey)),
            kVK_PageDown: ("⇟", character(NSPageDownFunctionKey)),
        ]
        for (index, code) in functionKeys.enumerated() {
            keys[code] = ("F\(index + 1)", character(NSF1FunctionKey + index))
        }
        return keys
    }()

    private var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return entries.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(modifiers)
        }
    }
}

enum Command: String, CaseIterable {
    case toggleSharing, togglePause, chooseRegion

    var title: String {
        switch self {
        case .toggleSharing: "Start or stop sharing"
        case .togglePause: "Pause or resume"
        case .chooseRegion: "Choose region"
        }
    }

    var defaultShortcut: Shortcut {
        let modifiers = controlKey | optionKey | cmdKey
        return switch self {
        case .toggleSharing: Shortcut(keyCode: kVK_ANSI_S, modifiers: modifiers, character: "s")
        case .togglePause: Shortcut(keyCode: kVK_ANSI_P, modifiers: modifiers, character: "p")
        case .chooseRegion: Shortcut(keyCode: kVK_ANSI_R, modifiers: modifiers, character: "r")
        }
    }
}

/// System-wide keyboard shortcuts. Carbon hot keys need no Accessibility permission.
@MainActor
final class HotKeys {
    typealias Action = () -> Void

    private(set) var actions: [UInt32: Action] = [:]
    private var bindings: [Shortcut: Action] = [:]
    private var references: [Shortcut: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1

    /// While suspended the key presses reach the app as normal, so they can be recorded.
    var isSuspended = false { didSet { if isSuspended != oldValue { register() } } }

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
            let hotKeys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard let action = hotKeys.actions[id.id] else { return OSStatus(eventNotHandledErr) }
                action()
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func update(_ bindings: [Shortcut: Action]) {
        self.bindings = bindings
        register()
    }

    /// False if macOS refused the shortcut.
    func isRegistered(_ shortcut: Shortcut) -> Bool { references[shortcut] != nil }

    private func register() {
        references.values.forEach { UnregisterEventHotKey($0) }
        references = [:]
        actions = [:]
        guard !isSuspended else { return }
        for (shortcut, action) in bindings {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5253_4852, id: nextID)
            guard RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr,
                  let reference else { continue }
            references[shortcut] = reference
            actions[nextID] = action
            nextID += 1
        }
    }
}
